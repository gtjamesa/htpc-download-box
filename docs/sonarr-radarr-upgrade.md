# Sonarr / Radarr upgrade research (#18)

Researched 2026-12-15 for #18: Sonarr 3.0.10 → 4.0.20 and Radarr 4.5.2 → 7.0.3 on the linuxserver images, plus what else in the stack to touch in the same pass. Claims cite primary sources (upstream source pinned to release tags, the Servarr wiki, linuxserver repos and registries). **UNCONFIRMED** marks anything no primary source settles.

Parts:
1. [Overview: run order and cross-cutting gotchas](#overview)
2. [Sonarr 3.0.10 → 4.0.20](#sonarr)
3. [Radarr 4.5.2 → 7.0.3](#radarr)
4. [Rest of the stack](#rest-of-the-stack)

## Overview

### Verdicts

- **Both direct jumps work, with no intermediate versions.** Each app runs every pending migration in order on startup. Sonarr: v3 DB at migration 169, 4.0.20 ships 170–217; linuxserver's `latest` already moved users 3.0.10 → 4.0.0 directly. Radarr: 4.5.2 DB at 221, 7.0.3 ships up to 243; no release note requires 5.x/6.x first, but no Servarr doc explicitly blesses the jump either.
- **Rollback is restore-only for both.** Neither old version can open the migrated DB, and the image swap makes no automatic backup.
- **Pins:** `linuxserver/sonarr:4.0.20.3014-ls9` and `linuxserver/radarr:7.0.3.10918-ls331` (the short `4.0.20` / `7.0.3` tags exist but float across weekly rebuilds). No volume, port or env changes.
- **Targets are still the latest stable** as of 2026-12-15. Sonarr 5 and Radarr 7.1.x are pre-release only.
- **Unchanged:** the cleanup script (`--verify-import`), Jackett/Torznab, qBittorrent 4.3.9 as the download client.
- **Bazarr 1.2.1 works with Sonarr 4** (source-checked) and **probably with Radarr 7** (source-compatible, runtime UNCONFIRMED). Upgrading it to 1.6.3 is recommended anyway for security (see Part 4).

### Run order

1. **Backup:** `./run-backup.sh`, then copy that archive out of the rotation (`KEEP_*`), so it isn't pruned.
2. **Record settings:** screenshot the items listed in Sonarr §2 "Record before upgrading" and the Radarr TL;DR step 1. That covers language profiles, release profiles with preferred words, scores, tags and indexer, Radarr Restrictions, quality profiles, naming formats, Connect, and remote path mappings.
3. **Integrity check:** run `sqlite3 <app>.db "PRAGMA integrity_check"` on copies of `sonarr.db` and `radarr.db`. Run `.recover` if either fails.
4. **Rehearse** each new image against a *copy* of its `/config` on a spare port with no download client. Wait for the migration log to finish, and **never restart mid-migration**.
5. **Upgrade the real containers:** `docker-compose pull sonarr radarr && docker-compose up -d sonarr radarr`. **Name the services**; see gotcha 1.
6. **Set up auth:** complete the first-run modal in each app (Forms). For Allowed Hosts, see gotcha 2.
7. **Fix up Sonarr:** custom formats, minimum CF score (gotcha 3), language CFs, the naming token.
8. **Fix up Radarr:** Release Profiles, Movie Folder Format, Min Upgrade Format Score, RSS interval.
9. **Restart Bazarr**, or upgrade it to 1.6.3, *after* both apps are migrated.
10. **Verify** everything in #18's "After" checklist.

### Cross-cutting gotchas

1. **Never `docker-compose pull` without service names.** `wireguard` and `organizr` float on `latest`, and recreating `vpn` recreates qbittorrent, jackett, flaresolverr and firefox. The current wireguard image has also dropped the iptables-legacy shim the `docs/vpn.md` kill switch relies on. #17 (Gluetun) replaces it anyway.
2. **Allowed Hosts (Radarr 6.4.3+).**
   - Picking "Disabled for Local Addresses" forces you to fill in Allowed Hosts.
   - Once it is set, Radarr rejects every request to an unlisted hostname, API-key calls included.
   - List every name Radarr is reached by: the LAN IP or hostname you browse to, and the hostname in Bazarr's Radarr settings. The Compose service name is *not* auto-allowed (UNCONFIRMED at runtime).
   - Sonarr 4.0.20's modal also has an Allowed Hosts field: leave it empty, which allows all hosts. Whether Sonarr enforces it the same way as Radarr wasn't researched.
   - The cleanup script's default `localhost` is always allowed.
3. **Sonarr negative preferred-word scores become hard rejections.** The minimum CF score defaults to 0, so set it below 0 to keep "prefer not" behaviour.
4. **Sonarr language profiles are deleted, not converted.** Record per-series assignments before upgrading.
5. **Long first start.** Sonarr re-parses every episode and subtitle file. Radarr's migration 243 rewrites all media info and forces a full TMDB metadata refresh.
6. **Restart Bazarr after Sonarr goes v3 → v4.** It chooses its SignalR client once, at startup.
7. **Don't rebuild the qbittorrent image during #18.** The Dockerfile ignores `VUETORRENT_VERSION` and installs the latest VueTorrent, which doesn't support qBittorrent 4.3.9. The qBittorrent upgrade must come *after* #18, because Sonarr 3.0.10 and Radarr 4.5.2 break on qBittorrent 5.x.
8. **Organizr iframes:** whether Forms login works inside an Organizr tab is UNCONFIRMED. Check it after the upgrade.

### Same pass or not (from Part 4)

- **Must:** fix the `CLAUDE.md` versions. Jackett is listed as `0.24.338`, but compose has `0.24.2508`.
- **Alongside:**
  - Bazarr → 1.6.3: critical CVEs in 1.2.1, published on 6767 outside the VPN. The DB/config migration is one-way. Upgrade it last.
  - Jackett → 0.25.x, FlareSolverr → v3.5.2, Firefox → v26.11.3.
  - Close dependabot PR #15, a bogus tag.
- **Separate issues:**
  - qBittorrent 4.3.9 → `5.3.1-libtorrentv1` plus the VueTorrent Dockerfile fix. This has to come after #18 and unblocks #20.
  - Dependabot rework: the `docker-compose` ecosystem isn't scanned, and auto-merge would be too broad.
- **Leave alone:** WireGuard (#17), Organizr (self-updates, and still uses `/api/v3`), the cleanup script's Python deps.

---

## Sonarr


Researched 2026-12-15. Every claim has a link to its source. Source-code links are pinned to commits:
- **v4** = tag `v4.0.20.3014`, commit [`cab419a`](https://github.com/Sonarr/Sonarr/tree/cab419ade8ac7fcab5bf80394ee492abd35d5f5a).
- **v3** = branch `v3` HEAD ("Bumped package version to 3.0.10"), commit [`2639c06`](https://github.com/Sonarr/Sonarr/tree/2639c069bc970c148024a42cb61f5f8611a58c4b).

Anything I could not confirm from a primary source is marked **UNCONFIRMED**.

### TL;DR / steps

1. **No intermediate version is needed.** v3.0.10's database is at migration 169. v4.0.20 contains every migration from 170 to 217 and runs them in order on startup with FluentMigrator's `MigrateUp()`. In Jan 2024 linuxserver's `latest` tag itself moved users straight from `3.0.10.1567-ls218` to `4.0.0.748-ls221`. (§1)
2. **Rollback means restoring a backup.** v4 drops the `LanguageProfiles` table and the `Preferred` column, both of which v3 reads. The wiki says a newer DB on an older version is "not supported". (§5)
3. **Before you start:**
   - Stop Sonarr and copy `${ROOT}/config/sonarr` somewhere the backup rotation will not prune.
   - Screenshot or export: Settings → Profiles (language profiles, release profiles with preferred words and their scores, tags and indexer), quality profiles, Media Management → episode naming formats, Indexers, Download Clients, Connect, Import Lists.
   - Record which series and import lists use which language profile. The migration deletes that link with no replacement. (§2)
4. **Pin the image to `linuxserver/sonarr:4.0.20`.** It exists on Docker Hub and GHCR/lscr.io. For an exact build, pin `4.0.20.3014-ls9`, which has the same digest today. No env, volume or port changes are needed. (§4)
5. **Rehearse on a copy first.** Run the new image against a copy of `/config` on another port, with no download client enabled, and read the migration log.
6. **Start the real container.** The UI shows a blocking "Authentication Required" modal. Choose **Forms**, set a username and password, and optionally set **Disabled for Local Addresses**. (§3)
7. **After migration:**
   - **Custom formats:** fix them, and remember negative preferred-word scores now **reject** releases. (§2, gotcha G1)
   - **Language:** build language custom formats, because nothing replaces language profiles automatically. (§2, G2)
   - **Naming:** check the naming format if it used `{Preferred Words}`. (§2, G3)
8. **Restart Bazarr** after Sonarr is on v4, so it picks the v4 SignalR client. Bazarr 1.2.1 already supports Sonarr v4. (§7)
9. **The cleanup script's `--verify-import` keeps working.** Endpoints, the `eventType=3` filter, `records[].downloadId` and `records[].data.droppedPath` are all unchanged. (§8a)

---

### 1. Is a direct 3.0.10 → 4.0.20 jump supported?

**Yes, as far as primary sources show. No intermediate version is required.**

- **Migration ranges.**
  - The v3 branch's last migration is `169_add_malayalam _and_ukrainian_languages.cs` ([v3 tree](https://github.com/Sonarr/Sonarr/tree/2639c069bc970c148024a42cb61f5f8611a58c4b/src/NzbDrone.Core/Datastore/Migration)).
  - v4.0.20 ships 170 through 217 ([v4 tree](https://github.com/Sonarr/Sonarr/tree/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration)). Numbers 207, 208, 213 and 216 are absent, and the gaps are harmless.
  - The v4 tree still contains every migration from 1 onwards, so a v3 database simply gets 170+ applied.
- **How the runner works.** `MigrationController.Migrate` calls `runner.MigrateUp()`, which applies every migration not yet in `VersionInfo`, in order. There is no minimum-version gate ([MigrationController.cs](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/Framework/MigrationController.cs#L74-L81)).
- **Docker precedent.** The [v4 release announcement](https://forums.sonarr.tv/t/sonarr-v4-released/33089) says Docker `:latest` users are moved to v4.
  - Docker Hub shows the last v3 build `3.0.10.1567-ls218` (2023-12-22) followed by `4.0.0.748-ls221` (2024-01-12). Source: Hub tag API `hub.docker.com/v2/repositories/linuxserver/sonarr/tags?name=4.0.0.7`.
  - So the same 3.0.10 → v4 jump was the default path for every linuxserver user.
- **The "cannot be upgraded directly" warning does not apply here.**
  - The wiki's "v3 **non-docker** installs **cannot** be upgraded directly to v4" ([FAQ](https://wiki.servarr.com/sonarr/faq#how-do-i-update-sonarr), [source L293](https://github.com/Servarr/Wiki/blob/a2528d6f75108a36e8621946dce6b712f84f89f6/sonarr/faq.md?plain=1#L293)) is about the in-app updater for native installs, which needs a reinstall.
  - For Docker the wiki just says "Repull your tag and update your container" ([same page](https://wiki.servarr.com/sonarr/faq#docker)).
- **Known migration failures.**
  - The announcement warns that some databases that worked in v3 break during v4's migrations. It points to the wiki's corrupt-database guide ([announcement](https://forums.sonarr.tv/t/sonarr-v4-released/33089)).
  - The wiki says: "Database corruption occurring when upgrading to v4 means your existing v3 database is corrupt… Downgrading to v3… does not… fix the underlying corruption." Remedies are restoring a backup or sqlite3 `.recover` ([FAQ: Database disk image is malformed](https://wiki.servarr.com/sonarr/faq#i-am-getting-an-error-database-disk-image-is-malformed)).
  - **Pre-check:** run `sqlite3 sonarr.db "PRAGMA integrity_check;"` on the copy before upgrading. This is a suggestion, not from a source.
  - The wiki also says `/config` must be on local storage, not NFS/SMB (same FAQ entry).
  - Searching Sonarr's GitHub issues for migration 171/175 failures found nothing specific.
  - **Possible failure (derived from code, never reported):** migration 171 names custom formats `{ProfileName}_{Id}` or `{ProfileName}_{Id}_{n}`, and `CustomFormats.Name` is `Unique()`. A release profile literally named like `Foo_1` could collide with an auto-generated name and fail the migration. Check that release profile names don't end in `_<number>`. **UNCONFIRMED.**

### 2. What the v4 migrations actually do

#### Language profiles → nothing (deleted)

[`175_language_profiles_to_custom_formats.cs`](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/175_language_profiles_to_custom_formats.cs#L25-L34):
- It converts `Language` (single) into a `Languages` array on `EpisodeFiles`, `History` and `Blocklist`.
- Then the line `// Migrate Language Profiles to CFs` is followed by **no code**.
- It drops `Series.LanguageProfileId` and `ImportLists.LanguageProfileId`, then `Delete.Table("LanguageProfiles")`.
- **⚠ G2:** language preferences are lost, not converted. Per-series and per-import-list language assignments are gone with no trace.

The wiki says to recreate them as custom formats (`LanguageSpecification`) scored in quality profiles. For "English only" it gives a `Language: Not English` CF with score −10000 ([v4 FAQ: Where have language profiles gone](https://wiki.servarr.com/sonarr/faq-v4#where-have-language-profiles-gone), [source](https://github.com/Servarr/Wiki/blob/d6dc67efaf2868a0b410ba625e93a91755421040/sonarr/faq-v4.md?plain=1#L74-L129)).

[`176_original_language.cs`](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/176_original_language.cs) adds `Series.OriginalLanguage` with default **English** for every existing series. An "Original language only" CF therefore treats every series as English until metadata refresh rewrites the field. **UNCONFIRMED** that a series refresh populates it, though that is the likely mechanism. Run a "Refresh & Scan" on all series before relying on it.

#### Preferred words → custom formats

[`171_add_custom_formats.cs`](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs):

- **One custom format per preferred-word line**, each with a single "Release Title" regex spec. The wiki says the same: "Every Preferred Word line will become it's own Custom Format" ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#file-naming-tokens)).
- **Naming** ([L86-L93](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L86-L93), [L121](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L121)):
  - `{ReleaseProfileName}_{ReleaseProfileId}`, or `Unnamed_{ReleaseProfileId}` if the profile had no name.
  - If the profile had more than one term, `_0`, `_1`, … is appended.
- **Regex.** Leading and trailing `/` and a trailing `/i` are stripped. **Terms that fail .NET regex validation are silently skipped** ([L104-L116](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L104-L116)).
- **Scores** ([L173-L176](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L173-L176)):
  - **Every** quality profile gets **every** migrated CF with the term's old score.
  - Terms from a *disabled* release profile get score 0.
  - New columns `MinFormatScore` and `CutoffFormatScore` default to 0 ([L26-L28](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L26-L28)).
  - Migration [212](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/212_add_minium_upgrade_format_score_to_quality_profiles.cs) adds `MinUpgradeFormatScore` = 1.
- **What is lost (from code):**
  - Release-profile **tags** and **indexer** restrictions on preferred words. CFs are global and scored per quality profile, and the CF table has no tag or indexer column ([L20-L23](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L20-L23)). A preferred word that only applied to tagged anime series now applies to everything.
  - The `Preferred` and `IncludePreferredWhenRenaming` columns are dropped.
  - **Release profiles that only had preferred words (empty Must/Must-Not) are deleted** ([L35-L39](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L35-L39)).
  - Must Contain / Must Not Contain stay in release profiles ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#must-not-contain)).
- **⚠ G1: negative scores change meaning.**
  - In v3 the preferred-word score was only used to rank and upgrade ([v3 DownloadDecisionComparer L33](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/NzbDrone.Core/DecisionEngine/DownloadDecisionComparer.cs#L33)).
  - In v4, `CustomFormatAllowedbyProfileSpecification` **rejects** any release whose CF score is below the profile's `MinFormatScore`, which defaults to 0 ([L25](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/DecisionEngine/Specifications/CustomFormatAllowedByProfileSpecification.cs#L22-L28)).
  - So a v3 "prefer not, −10" term becomes "never grab". To keep the old behaviour, set each profile's Minimum Custom Format Score to a negative number.
- **⚠ G3: naming token.**
  - `{Preferred Words}` (and its `.`, `-`, `_` variants) in standard, daily and anime episode formats is rewritten to `{Custom Formats}` ([L221-L229](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/171_add_custom_formats.cs#L221-L229)).
  - The new token prints the **CF name**, not the matched word ([v4 FAQ: File Naming Tokens](https://wiki.servarr.com/sonarr/faq-v4#file-naming-tokens)). A rename would put names like `Unnamed_3_0` into filenames.
  - Rename the CFs first, or untick "Include Custom Format when renaming", then check Media Management.
- The announcement says migrated CFs "often need reworking" and may need deleting and re-adding ([announcement](https://forums.sonarr.tv/t/sonarr-v4-released/33089)).

#### Quality profiles and other settings touched

- [181](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/181_quality_definition_preferred_size.cs): Quality Definitions get `PreferredSize = MaxSize − 5`, only where `MaxSize > 5`.
  - **⚠ G4:** v4 adds stricter validation on save (min ≤ preferred ≤ max). Old values may fail when you next save Quality Definitions, and Sonarr will not migrate them: "values will need to be updated when saved" ([Sonarr#7272](https://github.com/Sonarr/Sonarr/issues/7272)).
- [214](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/214_fake_bluray576p.cs)/[215](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/215_add_blurary576p_quality_in_profiles_with_grouped_blurary480p.cs): a new Bluray-576p quality is inserted into every profile, grouped with Bluray-480p.
- [189](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/189_add_colon_replacement_to_naming_config.cs): colon replacement defaults to `4` = `Smart` ([enum](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Organizer/FileNameBuilder.cs#L1269-L1277)). That matches v3's hard-coded "colon-space → space-dash-space" ([v3 FileNameBuilder L348](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/NzbDrone.Core/Organizer/FileNameBuilder.cs#L348)), so filenames should not change.
- [173](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/173_remove_omg.cs) deletes any `Omgwtfnzbs` indexers. Not relevant here.
- [201](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/201_email_encryption.cs) converts Email notification `requireEncryption` → `useEncryption`.
- [210](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/210_add_monitored_seasons_filter.cs) rewrites custom series filters that used `hasUnmonitoredSeason`.
- [188](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/188_postgres_update_timestamp_columns_to_with_timezone.cs) deletes all rows in `Commands`, which is command history only.
- [178](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/178_list_sync_time.cs) resets import-list last-sync info.
- [203](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/203_release_type.cs), [204](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/204_add_release_hash.cs), [195](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/195_parse_language_tags_from_existing_subtitle_files.cs) and [198](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/198_parse_titles_from_existing_subtitle_files.cs) re-parse every episode file or subtitle row. On a large library the first start will be slow, so don't kill it mid-migration.
- The other migrations only add columns or tables with defaults (new notification triggers, auto-tagging, runtime, tags on download clients, and so on).

#### Record before upgrading

- **Settings → Profiles:**
  - Every language profile: languages, order, cutoff, upgrade allowed.
  - Every release profile: name, enabled, Must/Must Not, preferred words with scores, "include preferred when renaming", **tags**, **indexer**.
  - Every quality profile.
- Which language profile each series uses (series list column, or the `/api/v3/series` → `languageProfileId` dump). Do the same for import lists.
- **Media Management:** episode, daily, anime and season folder formats.
- **Settings → Quality:** the size definitions.
- **Settings → Indexers, Download Clients, Connect, Import Lists:** screenshot each. Note any Boxcar notification (§8) and any remote path mappings.
- **Settings → General:** current authentication settings and the API key. Bazarr and the cleanup script use the key, and it is preserved because it lives in `config.xml`.

### 3. Authentication

- **What is mandatory.**
  - "As of Sonarr v4, Authentication is Mandatory." `AuthenticationRequired` and `AuthenticationMethod` are required attributes in `config.xml` ([v4 FAQ: Forced Authentication](https://wiki.servarr.com/sonarr/faq-v4#forced-authentication)).
  - The method `None` is "no longer valid" ([FAQ: locked out](https://wiki.servarr.com/sonarr/faq#help-i-have-forgotten-my-password)).
- **Methods** ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#authentication-method); [enum](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Authentication/AuthenticationType.cs)):
  - `Forms`: login page. Recommended.
  - `Basic`: browser pop-up. Not recommended; v5 treats it as Forms.
  - `External`: config file only. It disables app authentication, for use behind Authelia and similar.
- **Required** ([enum](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Authentication/AuthenticationRequiredType.cs)):
  - `Enabled` is the default ([ConfigFileProvider L220-L223](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Configuration/ConfigFileProvider.cs#L220-L223)).
  - `DisabledForLocalAddresses`.
- **What "local" means** ([UiAuthorizationHandler](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Http/Authentication/UiAuthorizationHandler.cs#L26-L50), [IsLocalAddress](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Common/Extensions/IpAddressExtensions.cs)):
  - Loopback, 10/8, 172.16/12, 192.168/16, 169.254/16, and IPv6 link-local, unique-local and site-local.
  - CGNAT 100.64/10 only counts if `TrustCgnatIpAddresses` is set; this option was added in [4.0.12](https://github.com/Sonarr/Sonarr/pull/7436).
  - **⚠ G5:** the bypass is skipped for any request carrying `X-Forwarded-For`. Access through a reverse proxy that adds XFF will always ask for a login.
  - The Docker bridge gateway (172.x) counts as local, so the LAN and the host-run cleanup script are covered.
- **First start.**
  - When the method is `None` (any v3 install without auth), the UI opens a blocking `AuthenticationRequiredModal` ([Page.js L114-L116](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/frontend/src/Components/Page/Page.js#L114-L116)).
  - It asks for: Authentication Method, Authentication Required, Username, Password, Password Confirmation, and Allowed Hosts ([modal](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/frontend/src/FirstRun/AuthenticationRequiredModalContent.tsx)).
  - Leave Allowed Hosts empty, which "allow[s] all hosts" ([en.json](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Localization/Core/en.json)).
- **Presetting it.**
  - Stop the container and edit `/config/config.xml`:
    ```xml
    <AuthenticationMethod>Forms</AuthenticationMethod>
    <AuthenticationRequired>DisabledForLocalAddresses</AuthenticationRequired>
    ```
    The values come from the [v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#authentication-required).
  - Only the **topmost** `AuthenticationMethod` entry is used, so don't duplicate it ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#authentication-method)).
  - Alternatively use env vars `SONARR__AUTH__METHOD` and `SONARR__AUTH__REQUIRED`, which override config.xml ([env var docs](https://wiki.servarr.com/sonarr/environment-variables), [source](https://github.com/Servarr/Wiki/blob/d459353e05d339c0ab2e698167eb30de9c969295/sonarr/environment-variables.md?plain=1#L35-L39)).
  - **UNCONFIRMED:** what happens with `Forms` preset but no user in the `Users` table. Probably you can only log in from local addresses until you set credentials in Settings → General. **Recommend using the first-run modal instead of presetting.**
- **Lock-out recovery.** Stop Sonarr, delete the `AuthenticationMethod` line, and restart. You'll be prompted again ([FAQ](https://wiki.servarr.com/sonarr/faq#help-i-have-forgotten-my-password)).
- **API clients are unaffected.** The API key is still accepted via the `X-Api-Key` header or the `apikey` query ([AuthenticationBuilderExtensions L61-L62](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Http/Authentication/AuthenticationBuilderExtensions.cs#L61-L62)).
- **UNCONFIRMED:** whether Organizr's iframe tab keeps a Forms session (third-party cookie and SameSite behaviour). Test it after the upgrade.

### 4. linuxserver image

- **Tags, verified 2026-12-15 against the Docker Hub tag API and the GHCR registry** (lscr.io sends auth to `ghcr.io`):
  - `linuxserver/sonarr:4.0.20`, `4.0.20.3014-ls9`, `version-4.0.20.3014` and `latest` all resolve to digest `sha256:b1741c12b620ed9345bafd5b0266c28ac8c44b46a3ee8548ab0f15c501d54156` on both Docker Hub and `ghcr.io/linuxserver/sonarr`.
  - **`linuxserver/sonarr:4.0.20` is valid.** It is a floating tag rebuilt weekly: ls1 through ls9 between 2026-10-24 and 2026-12-12.
  - For a reproducible pin use `4.0.20.3014-ls9`, or `4.0.20@sha256:b1741c…`.
  - Matching release: [linuxserver/docker-sonarr 4.0.20.3014-ls9](https://github.com/linuxserver/docker-sonarr/releases/tag/4.0.20.3014-ls9).
  - Note that the ls counter reset from `ls329` (2026-10-15) to `ls1` (2026-10-20, [release](https://github.com/linuxserver/docker-sonarr/releases/tag/4.0.20.3014-ls1)), so ls numbers are not monotonic. Reason **UNCONFIRMED**.
  - The old pin `3.0.10` = `3.0.10.1567-ls218`, the final v3 build.
- **Runtime and base image.**
  - The 3.0.10 image was `baseimage-ubuntu:jammy` with mono, launched as `mono --debug Sonarr.exe` ([Dockerfile @3.0.10.1567-ls218](https://github.com/linuxserver/docker-sonarr/blob/3.0.10.1567-ls218/Dockerfile), [run](https://github.com/linuxserver/docker-sonarr/blob/3.0.10.1567-ls218/root/etc/s6-overlay/s6-rc.d/svc-sonarr/run)).
  - The v4 image is `baseimage-alpine:3.24` with Sonarr's `linuxmusl`/`netcore` build (self-contained .NET), launched as `/app/sonarr/bin/Sonarr` ([Dockerfile @2b4de3f](https://github.com/linuxserver/docker-sonarr/blob/2b4de3f46ef8f4a03b2aef9f343c7e2861d94b19/Dockerfile), [run](https://github.com/linuxserver/docker-sonarr/blob/2b4de3f46ef8f4a03b2aef9f343c7e2861d94b19/root/etc/s6-overlay/s6-rc.d/svc-sonarr/run)).
  - The v4 announcement: ".NET 6, removing the Mono dependency" ([announcement](https://forums.sonarr.tv/t/sonarr-v4-released/33089)). Media probing moved from MediaInfo to ffprobe ([migration 163](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/163_mediainfo_to_ffmpeg.cs); announcement).
- **`/config` path and permissions are unchanged.**
  - Both images run with `-data=/config` and `XDG_CONFIG_HOME=/config/xdg`.
  - Both `lsiown -R abc:abc /config` on start: [v3 init](https://github.com/linuxserver/docker-sonarr/blob/3.0.10.1567-ls218/root/etc/s6-overlay/s6-rc.d/init-sonarr-config/run), [v4 init](https://github.com/linuxserver/docker-sonarr/blob/2b4de3f46ef8f4a03b2aef9f343c7e2861d94b19/root/etc/s6-overlay/s6-rc.d/init-sonarr-config/run).
  - New in v4: `TMPDIR=/run/sonarr-temp`, which init creates, plus optional non-root (`--user`) and read-only container support ([docs](https://docs.linuxserver.io/images/docker-sonarr/)).
- **Env vars are unchanged:** `PUID`, `PGID`, `TZ`, and optional `UMASK` ([docs](https://docs.linuxserver.io/images/docker-sonarr/)). `UMASK_SET` has been deprecated since 2021 ([changelog](https://github.com/linuxserver/docker-sonarr/blob/2b4de3f46ef8f4a03b2aef9f343c7e2861d94b19/readme-vars.yml#L103)); the Sonarr service doesn't use it.
- **Volumes and port are unchanged:** `/config`, `/tv`, `/downloads`, port 8989.
- **No compose change is needed beyond the tag.**
- `develop` is now v5 ([changelog 12.10.26](https://github.com/linuxserver/docker-sonarr/blob/2b4de3f46ef8f4a03b2aef9f343c7e2861d94b19/readme-vars.yml#L83)). Never use `develop`.

### 5. Rollback

- **3.0.10 cannot use a v4 database.**
  - Migration 175 drops the `LanguageProfiles` table and `Series.LanguageProfileId`, and changes `Language` → `Languages`.
  - Migration 171 drops `ReleaseProfiles.Preferred`.
  - v3 code reads all of these, for example `model.Series.LanguageProfile` in [v3 HistoryModule](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/Sonarr.Api.V3/History/HistoryModule.cs#L55).
  - The wiki: "you are using a newer database with an older \*Arr version which is not supported". It lists errors like `Error parsing column 45 (Language=31 - Int64)` and `The DataMapper was unable to load the following field: 'Languages'` ([FAQ: Can I switch between branches](https://wiki.servarr.com/sonarr/faq#can-i-switch-between-branches)).
  - **The only rollback is restoring a pre-upgrade copy and re-pinning `3.0.10`.**
- **Backup options.**
  - **Built-in** (System → Backup → Backup Now): a zip of `config.xml` and a consistent copy of `sonarr.db` ([BackupService L90-L91](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Backup/BackupService.cs#L90-L91)). Restore it via System → Backup → Restore Backup ([FAQ: Backup/Restore](https://wiki.servarr.com/sonarr/faq#how-do-i-backuprestore-my-sonarr)). It does **not** include `MediaCover/` or `logs.db`.
  - **File-system copy:** stop Sonarr, then copy the whole AppData (`/config`).
  - **To restore a file-system copy:** stop the container, delete the contents including `sonarr.db-wal`/`-journal`/`-shm`, copy the backup back, and start (same FAQ).
  - **Files that matter:** `sonarr.db` (all state) and `config.xml` (API key, port, auth, URL base). The rest is regenerable: `logs.db`, `MediaCover/`, `Backups/`, `logs/`.
- **This repo.** `run-backup.sh` stops the containers and tars all of `${ROOT}/config/` plus `.env`. That is a valid file-system copy. Per #18, keep a copy outside the rotation (`KEEP_*`) so it isn't pruned.

### 6. Version status (2026-12-15)

- **4.0.20.3014 is the latest stable.**
  - It is GitHub's `releases/latest` (2026-09-16) ([release](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.20.3014)).
  - Sonarr's update service shows `v4-stable` = `4.0.20.3014` (`http://services.sonarr.tv/v1/releases`, the same endpoint the linuxserver Dockerfile queries).
- **v5 is not stable.**
  - Every `v5.0.0.*` GitHub release is marked pre-release; the newest is `v5.0.0.3119` (2026-12-07) ([release](https://github.com/Sonarr/Sonarr/releases/tag/v5.0.0.3119)).
  - The update service has only `v5-nightly` (branch `develop`).
  - linuxserver ships v5 only on `develop`.
- **The target stays 4.0.20.** The newest v4 nightly is 4.0.20.3012, which is older than stable.

### 7. Bazarr 1.2.1 with Sonarr v4

**Compatible.** No Bazarr bump is required for Sonarr v4.

- Bazarr [v1.1.1](https://github.com/morpheus65535/bazarr/releases/tag/v1.1.1) "Fixed compatibility with the latest nightly version of Sonarr v4".
- Bazarr [v1.1.3](https://github.com/morpheus65535/bazarr/releases/tag/v1.1.3) "Removed call to deprecated language profile endpoint in Sonarr v4" (#1998). So **1.1.3 is the effective minimum**, and 1.2.1 is newer.
- **Confirmed in the 1.2.1 source:**
  - `get_profile_list()` returns an empty list instead of calling `/api/v3/languageprofile` when the Sonarr version doesn't start with `3.` ([utils.py L16-L22](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/sonarr/sync/utils.py#L16-L22)).
  - The series parser tolerates a missing `languageProfileId` ([parser.py L35-L42](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/sonarr/sync/parser.py#L35-L42)).
  - Episode audio language reads v4's `episodeFile.languages` array ([parser.py L105-L122](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/sonarr/sync/parser.py#L105-L122)).
- **⚠ G6: restart Bazarr after upgrading Sonarr.** Bazarr picks its SignalR client once, at module load, from the Sonarr version: legacy for `0.`/`2.`/`3.`, the core-SignalR client otherwise ([signalr_client.py L343](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/app/signalr_client.py#L343)). The version is also cached for 60 s ([info.py L23](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/sonarr/info.py#L23)).
- **Minor:** with v4 there is no series-level audio language from a language profile. Bazarr falls back to per-file `languages`, or to embedded-track parsing if enabled. This is expected behaviour, not a break.
- The latest Bazarr is [v1.6.3](https://github.com/morpheus65535/bazarr/releases/tag/v1.6.3) (2026-12-13), for reference only. Radarr 7 compatibility is out of scope here.

### 8. Other gotchas

#### 8a. `.utils/cleanup/cleanup_downloads.py` against v4

The script makes two calls:
- `GET /api/v3/system/status` with the `X-Api-Key` header.
- `GET /api/v3/history?pageSize=1000&eventType=3`, then reading `records[].downloadId` and `records[].data.droppedPath`.

| Used by script | v3.0.10 | v4.0.20 | Verdict |
|---|---|---|---|
| `/api/v3/system/status` | exists | `[V3ApiController]` + `[HttpGet("status")]` ([SystemController L16,L56](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Api.V3/System/SystemController.cs#L56)) | holds |
| `X-Api-Key` header | yes | yes ([L61](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Http/Authentication/AuthenticationBuilderExtensions.cs#L61)); works regardless of UI auth | holds |
| `/api/v3/history` paging, `pageSize` | Nancy, any query key becomes a filter ([RestModule L243-L320](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/Sonarr.Http/REST/RestModule.cs#L243-L320)) | ASP.NET `PagingRequestResource`, no pageSize cap ([PagingResource.cs](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Http/PagingResource.cs)); default sort `date` desc, the same as v3 | holds |
| `eventType=3` | single filter, cast to enum ([HistoryModule L67-L75](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/Sonarr.Api.V3/History/HistoryModule.cs#L67-L75)) | `[FromQuery(Name="eventType")] int[]`, so `eventType=3` binds ([HistoryController L65-L80](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Api.V3/History/HistoryController.cs#L65-L80)) | holds |
| enum value 3 = `DownloadFolderImported` | yes ([v3](https://github.com/Sonarr/Sonarr/blob/2639c069bc970c148024a42cb61f5f8611a58c4b/src/NzbDrone.Core/History/EpisodeHistory.cs#L33-L43)) | yes, the enum is unchanged ([v4](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/History/EpisodeHistory.cs#L34-L44)) | holds |
| `records[].downloadId` | yes | `HistoryResource.DownloadId` ([HistoryResource](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Api.V3/History/HistoryResource.cs#L25)), camelCase | holds |
| `records[].data.droppedPath` | `Data["DroppedPath"]` | still `Data["DroppedPath"]` ([HistoryService L219](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/History/HistoryService.cs#L219)); dictionary keys camelCased by `DictionaryKeyPolicy = CamelCase` ([STJson L29](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Common/Serializer/System.Text.Json/STJson.cs#L29)) | holds |

- **Response changes the script doesn't read:**
  - `eventType` is now serialized as a camelCase **string** (`"downloadFolderImported"`) via `JsonStringEnumConverter` ([STJson L33](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Common/Serializer/System.Text.Json/STJson.cs#L33)).
  - `language` is now `languages[]`.
  - `customFormats` and `customFormatScore` are added.
- **Watch:** v4 computes custom formats for every history row ([HistoryResource.ToResource](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/Sonarr.Api.V3/History/HistoryResource.cs#L44-L45)). With `pageSize=1000` against the script's `timeout=10`, a large history could time out, and the script would then report everything "not imported". It fails safe, since it skips deletion. **UNCONFIRMED** whether this happens in practice. Check it in the post-upgrade dry run.
- **Verdict:** no code change is needed. Re-run `--dry-run --verify-import` after the upgrade, as #18 already lists.

#### 8b. Removed or changed features

Diff of provider directories between the v3 and v4.0.20 trees:
- **Removed:** the Boxcar notification, and the Omgwtfnzbs and Rarbg indexers.
- **Added:** Apprise, Ntfy, Signal, Notifiarr, Pushcut and Simplepush notifications; the Freebox download client; AniList, MyAnimeList, IMDb, Simkl, RSS and Custom import lists; Plex and Kometa metadata.
- Sources: [v3 Notifications](https://github.com/Sonarr/Sonarr/tree/2639c069bc970c148024a42cb61f5f8611a58c4b/src/NzbDrone.Core/Notifications), [v4 Notifications](https://github.com/Sonarr/Sonarr/tree/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Notifications), [v4 Indexers](https://github.com/Sonarr/Sonarr/tree/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Indexers).
- Plex Home Theater was already removed in v3 (migration 161). Plex Server and Kodi connections still exist.
- **API v2 removed.** Only v3 remains ([announcement](https://forums.sonarr.tv/t/sonarr-v4-released/33089)).
- **Mass Editor and Season Pass pages removed.** Their functions moved to Series → Select Series ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#where-has-the-mass-editor-gone)).
- **Download clients and Completed Download Handling.** Per-client "Remove Completed/Failed" already came in v3 (migration [158](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/158_cdh_per_downloadclient.cs), within v3's 1–169). v4 adds optional download-client **tags** ([191](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/191_add_download_client_tags.cs)), nullable and so untagged by default. Nothing in CDH or remote path mappings is migrated or reset.
- **Series types:** unchanged. Standard, daily and anime remain; I found no migration touching `SeriesType`.

#### 8c. qBittorrent

- The repo's image is built `FROM lscr.io/linuxserver/qbittorrent:14.3.9`, which is qBittorrent 4.3.9.
- v4.0.20 still auto-selects between the WebAPI v1 and v2 proxies ([QBittorrentProxySelector L80-L90](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Download/Clients/QBittorrent/QBittorrentProxySelector.cs#L80-L90)). It only feature-gates newer API versions, for example share limits at API ≥ 2.8.1 ([QBittorrent.cs L79](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Download/Clients/QBittorrent/QBittorrent.cs#L79)).
- 4.3.9 is expected to work. **UNCONFIRMED** exact WebAPI version of 4.3.9.
- Several qBittorrent fixes landed in later v4 releases: cookie reuse and basic-auth fix in [4.0.18](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.18.2971)/[4.0.19](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.19.2979), and qBit 5.0 states in [4.0.11](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.11.2680).
- Run the connection test after the upgrade.

#### 8d. Jackett / Torznab

- No Torznab-breaking change found. Migration [172](https://github.com/Sonarr/Sonarr/blob/cab419ade8ac7fcab5bf80394ee492abd35d5f5a/src/NzbDrone.Core/Datastore/Migration/172_add_SeasonSearchMaximumSingleEpisodeAge_to_indexers.cs) only adds `SeasonSearchMaximumSingleEpisodeAge` (default 0) to indexers.
- [4.0.6](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.6.1805) excludes invalid releases in the Torznab parser.
- Jackett's `/all` aggregate endpoint has been unsupported since 3.0.6.1457, so it is not new in v4 ([FAQ](https://wiki.servarr.com/sonarr/faq#jackett-all-endpoint)). Make sure each tracker is its own indexer.
- Run the test on each indexer after the upgrade.

#### 8e. Miscellaneous

- **Reverse proxy:** the mono → .NET change needs `proxy_set_header Host $host;` (nginx) or `ProxyPreserveHost On` (Apache) ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#my-reverse-proxy-doesnt-work-anymore)). This only matters if a proxy sits in front.
- **Episode runtimes:** may show 0 until refreshed ([v4 FAQ](https://wiki.servarr.com/sonarr/faq-v4#episodes-showing-runtimes-of-0)).
- **API clients:** `seriesTitle` was removed from `EpisodeResource` in [4.0.6](https://github.com/Sonarr/Sonarr/releases/tag/v4.0.6.1805). This does not affect the cleanup script.

---

## Radarr


Researched 2026-12-15 for issue #18. Sources: Radarr git history and tags, the Servarr wiki source (`Servarr/Wiki` @ `426265d`), `linuxserver/docker-radarr`, Docker Hub and ghcr.io, and Bazarr source at `v1.2.1`. **UNCONFIRMED** marks anything no primary source settles.

Link shorthand: `R@tag:path` means `https://github.com/Radarr/Radarr/blob/<tag>/<path>`, and a 9-character hash means `https://github.com/Radarr/Radarr/commit/<sha>`. Every hash below is also written out as a full link.

---

### TL;DR / steps

- **A direct jump works the way Radarr is built, but no document says it is supported.** At startup Radarr runs FluentMigrator `MigrateUp()`, which applies every pending migration in order. All migrations from `001` through `243` are still in the 7.0.3 tree, and no release requires an intermediate version. A 4.5.2 database is at schema 221. Test the jump on a copy first. ([MigrationController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/Framework/MigrationController.cs), [migration dir](https://github.com/Radarr/Radarr/tree/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration))
- **There is no way back except restoring the backup.** 4.5.2 reads tables that v5 renames (`Profiles`, `Restrictions`), and Radarr has no guard against older versions opening a newer database.
- **Docker upgrades make no automatic backup.** Radarr only creates its "update" backup through the in-app updater ([InstallUpdateService.cs#L144](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Update/InstallUpdateService.cs#L144)), and the lsio image disables that updater (`UpdateMethod=docker`, [Dockerfile](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/Dockerfile)).
- **Login becomes mandatory, and from 6.4.3 Allowed Hosts matters too.** Choosing "Disabled for Local Addresses" makes Allowed Hosts required. Once Allowed Hosts is set, any request whose `Host` is not listed is rejected. That includes Bazarr's.
- **The tag `linuxserver/radarr:7.0.3` exists** (amd64 and arm64), but it moves with every weekly lsio rebuild. Pin `7.0.3.10918-ls331` for an exact build.
- **The cleanup script works unchanged on v7** (endpoints, `eventType=3`, `records`, `downloadId` and `data.droppedPath` are all the same).
- **Bazarr 1.2.1 should work, but nobody has tested it against v7 (UNCONFIRMED).** Every endpoint and field it reads is still in the v7 API. One known profile-sync crash was fixed in Bazarr 1.5.2.

#### Steps

1. **Before:** stop Radarr and copy the whole `${ROOT}/config/radarr` folder somewhere that `run-backup.sh` does not prune. Note down Settings → Indexers → *Restrictions*, Profiles, and Settings → General.
2. Check the copy's database: `sqlite3 radarr.db "PRAGMA integrity_check"`, and run `.recover` if it fails. The one confirmed 4.x→5.x migration failure was latent corruption, fixed with `.recover` ([#9240](https://github.com/Radarr/Radarr/issues/9240), [wiki: malformed DB](https://wiki.servarr.com/radarr/faq#i-am-getting-an-error-database-disk-image-is-malformed)).
3. **Dry run:** start `linuxserver/radarr:7.0.3.10918-ls331` on a *copy* of the config, on a different port with no download client traffic. Run `docker logs -f` and wait for the `*** Migrating ... ***` lines to finish. **Do not restart while migrations run.** A restart during migration leaves the schema half-applied (`no such index ...`, [#10187](https://github.com/Radarr/Radarr/issues/10187)).
4. **Upgrade:** change `docker-compose.yml` to `linuxserver/radarr:7.0.3.10918-ls331` (or `:7.0.3`), then run `docker-compose up -d radarr` and watch the logs.
5. **First UI load:** a modal that cannot be dismissed asks for the Authentication Method (Forms), Authentication Required, username and password, and Allowed Hosts. See §3.
6. **After:**
   - Check the indexers (Jackett) and qBittorrent with Test.
   - Run one movie from search to import.
   - Run Bazarr → System → Tasks → "Sync with Radarr".
   - Run `cleanup_downloads.py --dry-run --verify-import`.
   - Check System → Status for health warnings.
7. **Rollback:** stop the container, swap the whole config folder back, and re-pin `4.5.2`. See §5.

---

### 1. Is a direct 4.5.2 → 7.0.3 upgrade supported?

- **How it works:** at startup `DbFactory.CreateMain` calls `_migrationController.Migrate(...)`. That runs FluentMigrator `runner.MigrateUp()` with no target version, so every migration not yet recorded in `VersionInfo` runs in order. ([DbFactory.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/DbFactory.cs), [MigrationController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/Framework/MigrationController.cs))
- **The full migration chain ships in 7.0.3:** `000_database_engine_version_check`, `001_initial_setup`, `002_103_sonarr_squashed`, then 104 through 243 with no gaps that matter. The newest migration in each version:

  | Version | Newest migration |
  |---|---|
  | 4.5.2 | 221 |
  | 5.0.3 | 233 |
  | 5.28 / 6.0.4 / 6.4.4 | 242 |
  | 7.0.3 | 243 |

  Taken from `git ls-tree` of each tag ([4.5.2 dir](https://github.com/Radarr/Radarr/tree/v4.5.2.7388/src/NzbDrone.Core/Datastore/Migration), [7.0.3 dir](https://github.com/Radarr/Radarr/tree/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration)).
  - Migrations 215 and 216 have lower numbers than 221 but first ship in v5.0.0. FluentMigrator runs any version not yet applied, so they run too.
- **No intermediate version is required.** Neither the release notes for 5.0.0/5.0.3, 6.0.0/6.0.4 and 7.0.0/7.0.3 nor the wiki name one. The release notes say only *"If you are using docker you will need to update the container image. Do not attempt to update Radarr within an existing docker container."* ([v5.0.3](https://github.com/Radarr/Radarr/releases/tag/v5.0.3.8127), [v6.0.4](https://github.com/Radarr/Radarr/releases/tag/v6.0.4.10291), [v7.0.3](https://github.com/Radarr/Radarr/releases/tag/v7.0.3.10918)). **UNCONFIRMED:** no Servarr statement explicitly supports the 4.5.2→7.0.3 jump.
- **Migrations 4.5.2 will run** (222–243 plus 215/216). These change data:

  | Migration | First in | Effect |
  |---|---|---|
  | [215_add_salt_to_users](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/215_add_salt_to_users.cs) | 5.0.0 | PBKDF2 password columns ([104aadf](https://github.com/Radarr/Radarr/commit/104aadfdb7feb7143c41da790496a384ffb29fc8)) |
  | [216_clean_alt_titles](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/216_clean_alt_titles.cs) | 5.0.0 | drops `Language`, `Votes`, `VoteCount` and `SourceId` from `AlternativeTitles` |
  | [222_remove_rarbg](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/222_remove_rarbg.cs) | 4.6.0 | **deletes** any Rarbg indexer rows |
  | [224_list_sync_time](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/224_list_sync_time.cs) | 4.7.0 | **deletes** the global `importlistsyncinterval` setting; the sync interval is now per list ([bd18440](https://github.com/Radarr/Radarr/commit/bd1844030d8af2941af234391cfe5117c194ccc5)) |
  | [229_update_restrictions_to_release_profiles](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/229_update_restrictions_to_release_profiles.cs) | 5.0.0 | renames `Restrictions` → `ReleaseProfiles`; drops `Preferred` (stored by 4.5.2 but not shown in its UI); turns `Required`/`Ignored` into JSON arrays; **deletes profiles where both are empty** |
  | [230_rename_quality_profiles](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/230_rename_quality_profiles.cs) | 5.0.0 | `Profiles` → `QualityProfiles`; `ProfileId` → `QualityProfileId` on Movies and ImportLists |
  | [235_email_encryption](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/235_email_encryption.cs) | 5.x | Email notifications: `requireEncryption` → `useEncryption` |
  | [236_clear_last_rss_releases_info](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/236_clear_last_rss_releases_info.cs) | 5.x | resets the RSS "last release" markers; the first RSS sync after the upgrade has no marker to resume from |
  | [239_add_minimum_upgrade_format_score](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/239_add_minimum_upgrade_format_score_to_quality_profiles.cs) | 5.x | new `MinUpgradeFormatScore`, default **1** |
  | [243_mediainfo_multiple_streams](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/Migration/243_mediainfo_multiple_streams.cs) | 7.0.1 | rewrites every `MovieFiles.MediaInfo` JSON, 1000 rows per batch ([08924f0](https://github.com/Radarr/Radarr/commit/08924f0ffacfe83aa37237129851c87bab9455ae), [940e75e](https://github.com/Radarr/Radarr/commit/940e75e77f191364463a38eb63e62942aeb9bcb1), fixes for out-of-memory crashes); sets `MovieMetadata.LastInfoSync = 2026-01-01` for **all** movies, so the next refresh task re-fetches every movie's metadata |

  **UNCONFIRMED:** whether that forced refresh also triggers disk rescans or ffprobe passes.
- **Known migration failures and their fixes:**
  - **Latent corruption.** A 4.7.5→5.x upgrade failed with `Error creating main database`. `sqlite3 radarr.db .recover | sqlite3 recovered.db` fixed it ([#9240](https://github.com/Radarr/Radarr/issues/9240)). The wiki gives the same fix ([useful-tools: Recovering a Corrupt DB](https://wiki.servarr.com/useful-tools#recovering-a-corrupt-db)).
  - **Half-applied migrations.** Errors like `no such index: IX_History_DownloadId`. A maintainer said these *"usually happen when the database is corrupted or the user restarts too quickly when db migrations are running"* ([#10187](https://github.com/Radarr/Radarr/issues/10187)).
  - **Database on a network share or mergerfs with `direct_io`.** Keep `/config` on local disk ([wiki FAQ](https://wiki.servarr.com/radarr/faq#i-am-getting-an-error-database-disk-image-is-malformed)).
  - **A failed migration stops Radarr with `RadarrStartupException: Error creating main database`** ([DbFactory.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Datastore/DbFactory.cs)).

### 2. Breaking changes per major version

#### v5 (5.0.0 → 5.28; .NET 6, the same runtime as 4.5.2)

- **⚠ Authentication is mandatory** ([8911386](https://github.com/Radarr/Radarr/commit/8911386ed0fcaa5ed0a894e511a81ecc87e58d49); wiki: *"As of Radarr v5, Authentication is Mandatory"*, [FAQ](https://wiki.servarr.com/radarr/faq#forced-authentication)). Passwords move to PBKDF2 ([104aadf](https://github.com/Radarr/Radarr/commit/104aadfdb7feb7143c41da790496a384ffb29fc8)).
- **⚠ Restrictions become Release Profiles** ([99ff6aa](https://github.com/Radarr/Radarr/commit/99ff6aa9c43b29e873bfa335cdde3717758387ba), migration 229).
  - The `/api/v3/restriction` endpoint is gone; `ReleaseProfileController` replaces it ([R@v7.0.3.10918:src/Radarr.Api.V3/Profiles/Release/ReleaseProfileController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/Profiles/Release/ReleaseProfileController.cs)).
  - Review: Settings → Profiles → Release Profiles.
- **The API no longer returns API keys or passwords** for providers ([508a15e](https://github.com/Radarr/Radarr/commit/508a15e09ac1b08a90837d371353cdf11cd9ee3c)).
- **Removed providers:**
  - Rarbg indexer (4.6.0, [471a34e](https://github.com/Radarr/Radarr/commit/471a34eabfe875fc7bd2976d440c09d59df2236d))
  - Boxcar notification (5.2.3, [ff1987b](https://github.com/Radarr/Radarr/commit/ff1987be848b895e3ca23402fcaa8ba5d082e321))
  - Compared with 4.5.2, nothing else was removed from Indexers, Notifications, ImportLists or Download Clients. Additions: Pushcut, Pushsafer, Simkl, RQBit.
- **Global List Sync Interval setting removed** (4.7.0, [bd18440](https://github.com/Radarr/Radarr/commit/bd1844030d8af2941af234391cfe5117c194ccc5)).
- **RSS Sync Interval default 60 → 30 min** ([58eb24f](https://github.com/Radarr/Radarr/commit/58eb24ff89d78401ebe2170c21bb9f662b0ebaed)). This affects you only if the value was never saved explicitly: an unset setting falls back to the code default.
- **Deprecations later removed:**
  - Movie-file tokens in Movie Folder Format: deprecated in 5.23.3 ([2c5c99e](https://github.com/Radarr/Radarr/commit/2c5c99e9b7eb39528e930a7186ad593e24fcfcfe)), removed in 6.0.0
  - Kometa metadata: disabled in 5.16.1 ([a6d727f](https://github.com/Radarr/Radarr/commit/a6d727fe2a734163fcd23fb7e1180d285115d327)), removed in 7.0.2
  - API: `/api/v3/moviefile/editor` deprecated ([1d855ae](https://github.com/Radarr/Radarr/commit/1d855aed0072c806dc7e19739aa5c94789e8e3cd)); queue `sizeleft`/`timeleft` deprecated ([114d260](https://github.com/Radarr/Radarr/commit/114d260f42612117dad4f8219d1dac6b56136e14))
- **New settings to review:**
  - Download Client tags (migration 226)
  - Auto Tagging (227)
  - Delay Profile "bypass if above CF score" (228, default off)
  - Quality profile `MinUpgradeFormatScore` (239, default 1)
  - Remote Path Mapping validation: the local folder can no longer be `/` or a system folder ([b7be807](https://github.com/Radarr/Radarr/commit/b7be80744c874b2b80cc66890e4e802538e9afb1)), and the remote path cannot start with a space ([ac2d920](https://github.com/Radarr/Radarr/commit/ac2d92007e1654d82cd576296406981f331e0066))

#### v6 (6.0.0 → 6.4.4)

- **.NET 8** ([2235823](https://github.com/Radarr/Radarr/commit/2235823af313ea1f39fd1189b69a75fc5d380c41)). The target framework goes from `net6.0` to `net8.0` ([R@v6.0.4.10291:src/NzbDrone.Console/Radarr.Console.csproj](https://github.com/Radarr/Radarr/blob/v6.0.4.10291/src/NzbDrone.Console/Radarr.Console.csproj)).
- **linux-x86 (32-bit) builds dropped** ([265e931](https://github.com/Radarr/Radarr/commit/265e9314518b67e819c32a55ca5dcee80b726ad2)). This does not affect the lsio image (amd64/arm64).
- **Basic auth removed.** An existing `Basic` value is rewritten to `Forms` on load ([d478b40](https://github.com/Radarr/Radarr/commit/d478b404dff9b6fca1281841aac21f24c58dbadc), [8000abc](https://github.com/Radarr/Radarr/commit/8000abc2be7f7b207dd1ce098f959ab5c97c912e), [ConfigFileProvider.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Configuration/ConfigFileProvider.cs)).
- **⚠ Movie Folder Format can no longer contain movie-file tokens** such as quality or mediainfo ([f04bff8](https://github.com/Radarr/Radarr/commit/f04bff8e911ff960ff2a6ca10bcc271ef17dacd1)). Check Settings → Media Management → Movie Folder Format.
- **New quality profiles default to wanted language "Original"** ([80a9fa6](https://github.com/Radarr/Radarr/commit/80a9fa68de88132ab39aa05c2b72548e847569ae)). The change is in `QualityProfileService` only; existing profiles keep their language.
- **qBittorrent:** API-key auth support ([eec3efd](https://github.com/Radarr/Radarr/commit/eec3efdb317bdfc81d1a18c0d3af76d6d10cb096)), cookie reuse ([4e1e876](https://github.com/Radarr/Radarr/commit/4e1e87660094752d8f4dca40009ae29cda982e20)), Basic-auth fix ([4dcc7c7](https://github.com/Radarr/Radarr/commit/4dcc7c78317ec2a58578c35bfa6dae559d98548f)). All 6.2.1.
- **⚠ 6.4.3 adds "Trusted Networks" and "Allowed Hosts"** ([387d43d](https://github.com/Radarr/Radarr/commit/387d43d7aecc3dfa63f780bf93a72e0966aab319), [91c6dc4](https://github.com/Radarr/Radarr/commit/91c6dc4eac9883e8389145ff4728858442502212)). See §3.

#### v7 (7.0.0 → 7.0.3)

- **.NET 10** ([c7c6369](https://github.com/Radarr/Radarr/commit/c7c636925a715400c6f6e1797933ea9f6d02df6d); `net10.0` in [Radarr.Console.csproj](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Console/Radarr.Console.csproj)).
- **Auth additions:** OIDC ([5404ff7](https://github.com/Radarr/Radarr/commit/5404ff78b62360f030aa72c5c53160dd3f041c80)) and "Disabled for Localhost" ([9925802](https://github.com/Radarr/Radarr/commit/99258026555fe0a94d30fed33fcd4826ae29e76d)).
- **Kometa metadata consumer removed** (7.0.2, [4e4a818](https://github.com/Radarr/Radarr/commit/4e4a818311bca63d15cbba0063cf82bbe4e94d0b)).
- **Special reflink handling for BTRFS/ZFS removed** ([6c8f16e](https://github.com/Radarr/Radarr/commit/6c8f16ed150f5bb6d480fba52c8db5344a036546)).
- **Media info stores multiple audio and subtitle streams** ([0cd2fc2](https://github.com/Radarr/Radarr/commit/0cd2fc2ce43cf49434b6bd1ea94e660de02b5e98), migration 243).
  - The API keeps `audioLanguages` and `subtitles` as `[Obsolete]` but still fills them, `/`-joined as before ([MediaInfoResource.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/MovieFiles/MediaInfoResource.cs)).
  - Codec Id was dropped from audio streams in the API ([c0a0be6](https://github.com/Radarr/Radarr/commit/c0a0be6dde11ec4c9576366a7623322ea2a08775)).
- **Torznab/Newznab page size** now follows the indexer's `limits default`, clamped between min(100, max) and max ([a3fb071](https://github.com/Radarr/Radarr/commit/a3fb071ae9f630520fd0e116649f617b94d1a398)). Jackett advertises default=100 and max=100 ([TorznabCapabilities.cs](https://github.com/Jackett/Jackett/blob/master/src/Jackett.Common/Models/TorznabCapabilities.cs)), so nothing changes in practice.

#### Settings to review in the UI after the upgrade

1. Settings → General → Security and Host (auth, Allowed Hosts, Trusted Networks).
2. Settings → Profiles → Release Profiles (converted Restrictions).
3. Quality profiles (Min Upgrade Format Score).
4. Settings → Media Management → Movie Folder Format.
5. Settings → Indexers → RSS interval.
6. Import Lists (per-list sync).
7. Settings → Connect (Boxcar is gone).
8. Remote Path Mappings.
9. System → Status health checks.

### 3. Authentication

- **What is mandatory:** if `AuthenticationMethod` is `None`, the UI shows `AuthenticationRequiredModal` with `isOpen={!authenticationEnabled}` and `closeOnBackgroundClick={false}`. The modal cannot be dismissed. ([Page.tsx](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/frontend/src/Components/Page/Page.tsx), [AuthenticationRequiredModal.tsx](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/frontend/src/FirstRun/AuthenticationRequiredModal.tsx))
  - The modal asks for Authentication Method, Authentication Required, username and password, and (from 6.4.3) **Allowed Hosts**, which needs a restart to take effect ([AuthenticationRequiredModalContent.tsx](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/frontend/src/FirstRun/AuthenticationRequiredModalContent.tsx)).
- **Methods** (`AuthenticationType` enum, [AuthenticationType.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Authentication/AuthenticationType.cs)):

  | Method | Status |
  |---|---|
  | `None` | Not allowed: triggers the modal |
  | `Basic` | Obsolete; becomes `Forms` |
  | `Forms` | Recommended login page |
  | `External` | Hidden in the UI; set it in `config.xml` or env. Radarr does no auth of its own. |
  | `Oidc` | New in v7 |

  See the [wiki Security settings](https://wiki.servarr.com/radarr/settings#security).
  - The wiki FAQ still says OIDC is "NOT currently supported" ([FAQ](https://wiki.servarr.com/radarr/faq#authentication-method)). That page is out of date for v7.
- **Authentication Required** (`AuthenticationRequiredType`, [AuthenticationRequiredType.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Authentication/AuthenticationRequiredType.cs)):
  - `Enabled` is the default when the key is missing ([ConfigFileProvider.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Configuration/ConfigFileProvider.cs)).
  - `DisabledForLocalAddresses` treats loopback, RFC1918 and IPv6 link-local/ULA addresses as local, plus CGNAT if `TrustCgnatIpAddresses` is set. It **does not apply** to any request that carries an `X-Forwarded-For` header ([UiAuthorizationHandler.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Http/Authentication/UiAuthorizationHandler.cs), [IpAddressExtensions.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Common/Extensions/IpAddressExtensions.cs)).
  - `DisabledForLocalhost` (v7) allows loopback only.
- **⚠ Allowed Hosts (6.4.3+):**
  - The API refuses to save a blank Allowed Hosts when Authentication Required is not `Enabled` (`"Allowed Hosts is required when 'Authentication Required' is not 'Enabled'"`, [HostConfigController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/Config/HostConfigController.cs)).
  - If Allowed Hosts is empty, any host is accepted, and a health warning appears when auth is not `Enabled` ([AllowedHostsCheck.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/HealthCheck/Checks/AllowedHostsCheck.cs), [wiki](https://wiki.servarr.com/radarr/system#allowed-hosts-not-configured)).
  - If it is set, ASP.NET `UseHostFiltering()` allows only the listed hosts, plus `localhost`, `127.0.0.1`, `[::1]` and the container's own machine/DNS hostname ([ConfigureHostFilteringOptions.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Host/ConfigureHostFilteringOptions.cs), [Startup.cs#L260](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Host/Startup.cs#L260)). This applies to **every** request, including API-key calls.
  - So you must list every name used to reach Radarr: the LAN IP or hostname you browse to, and the hostname Bazarr is configured with (for example `radarr`, the Compose service name). The Compose service name is **not** the container hostname (that defaults to the container ID), so it is not allowed automatically. **UNCONFIRMED:** this last point was not tested at runtime.
- **Keys you can preset** in `config.xml`, or as environment variables:

  | config.xml key | Environment variable |
  |---|---|
  | `<AuthenticationMethod>` | `RADARR__AUTH__METHOD` |
  | `<AuthenticationRequired>` | `RADARR__AUTH__REQUIRED` |
  | `<AllowedHosts>` | `RADARR__SERVER__ALLOWEDHOSTS` |
  | `<TrustedNetworks>` | `RADARR__SERVER__TRUSTEDNETWORKS` |
  | `<TrustCgnatIpAddresses>` | `RADARR__AUTH__TRUSTCGNATIPADDRESSES` |

  Sources: [ConfigFileProvider.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Configuration/ConfigFileProvider.cs), [AuthOptions.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Common/Options/AuthOptions.cs), [Bootstrap.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Host/Bootstrap.cs), [wiki env vars](https://wiki.servarr.com/radarr/environment-variables).
  - Valid values: `Forms|External|Oidc` for the method; `Enabled|DisabledForLocalAddresses|DisabledForLocalhost` for Authentication Required.
  - Keep only one `AuthenticationMethod` element: *"only the topmost value will be used"* ([FAQ](https://wiki.servarr.com/radarr/faq#authentication-method)).
  - **Gotcha:** presetting `Forms` creates no user. Users are only created by `PUT /api/v3/config/host` (`_userService.Upsert`, [HostConfigController.cs#L201](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/Config/HostConfigController.cs#L201)). The simplest route is to let the first-run modal set it up. Opting out with `External` is the documented "no app auth" path for setups behind a proxy.
- **API keys are unaffected.** They work with any method, through the `X-Api-Key` header, the `?apikey=` query string, or `Authorization: Bearer`; SignalR also takes `?access_token=` ([ApiKeyAuthenticationHandler.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Http/Authentication/ApiKeyAuthenticationHandler.cs), [AuthenticationBuilderExtensions.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Http/Authentication/AuthenticationBuilderExtensions.cs)).
- **Locked out:** stop Radarr, delete the `AuthenticationMethod` line from `config.xml`, start it again, and the setup modal returns ([FAQ](https://wiki.servarr.com/radarr/faq#help-i-have-locked-myself-out)).

### 4. linuxserver image

- **Tags verified on 2026-12-15** through the Docker Hub tags API and the ghcr.io manifest endpoint (HTTP 200). All are multi-arch amd64 and arm64:

  | Tag | Behaviour |
  |---|---|
  | `7.0.3` | **Floating**: re-pointed on each lsio rebuild (ls328 on 2026-11-16 … ls331 on 2026-12-14) |
  | `version-7.0.3.10918` | |
  | `7.0.3.10918-ls331` | Exact build; same digest as `latest`, `sha256:07d984c2…` |

  So `linuxserver/radarr:7.0.3` is valid. Pin `7.0.3.10918-ls331` if you want an exact, reproducible build. Docker Hub `linuxserver/radarr` and `lscr.io/linuxserver/radarr` (backed by ghcr) are both valid names ([Docker Hub tags](https://hub.docker.com/r/linuxserver/radarr/tags), [README tags](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/README.md)).
- **Base image:** `baseimage-alpine:3.18` (4.5.2-ls177) → `baseimage-alpine:3.24` (7.0.3-ls331). New: `krb5-libs`; env `COMPlus_EnableDiagnostics=0`, `PGGSSENCMODE=disable`, `TMPDIR=/run/radarr-temp`. Still the musl x64 build from `radarr.servarr.com`. ([Dockerfile 4.5.2](https://github.com/linuxserver/docker-radarr/blob/4.5.2.7388-ls177/Dockerfile), [Dockerfile 7.0.3](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/Dockerfile), [readme-vars changelog](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/readme-vars.yml))
- **Architectures:** x86-64 and arm64 only. armhf/arm32v7 was deprecated on 06.06.23, and the last arm32v7 4.5.2 tag is ls175 ([readme-vars](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/readme-vars.yml)).
- **Nothing to change in `docker-compose.yml`.** The volumes are still `/config` with optional `/movies` and `/downloads`; port 7878; `PUID`, `PGID`, `TZ`, `UMASK`.
  - Startup still runs `lsiown -R abc:abc /config` and now also creates and chowns `/run/radarr-temp`. Radarr still starts with `-nobrowser -data=/config` ([init-radarr-config/run](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/root/etc/s6-overlay/s6-rc.d/init-radarr-config/run), [svc-radarr/run](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/root/etc/s6-overlay/s6-rc.d/svc-radarr/run)).
  - New and optional: read-only and non-root (`--user`) operation ([README](https://github.com/linuxserver/docker-radarr/blob/7.0.3.10918-ls331/README.md)).

### 5. Rollback

- **4.5.2 cannot use a v7 database.**
  - 4.5.2 maps `Profile` → table `Profiles` and `Restriction` → `Restrictions` ([R@v4.5.2.7388 TableMapping.cs](https://github.com/Radarr/Radarr/blob/v4.5.2.7388/src/NzbDrone.Core/Datastore/TableMapping.cs)). Migrations 229 and 230 rename both tables, and 216 drops columns.
  - No downgrade guard exists: `MigrateUp()` just finds nothing to apply, and the app then fails on schema errors.
  - The wiki: *"you are using a newer database with an older \*Arr version which is not supported"*, with errors like `Error parsing column…` or missing tables and columns ([FAQ: switch branches](https://wiki.servarr.com/radarr/faq#can-i-switch-between-branches)).
- **The only rollback is restoring the pre-upgrade files and re-pinning `linuxserver/radarr:4.5.2`.**
  - **A file copy is best:** stop Radarr, then copy the whole `/config`. To restore, delete the folder contents *including* any `.db-wal`/`.db-journal` files, then copy the backup back ([FAQ: backup/restore](https://wiki.servarr.com/radarr/faq#how-do-i-backuprestore-radarr)).
  - **The built-in backup zip** (System → Backup) contains only `config.xml` and `radarr.db` ([BackupService.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Backup/BackupService.cs)). It skips `logs.db`, `MediaCover/` and `Backups/`, which can be rebuilt.
  - **The files that matter** are `radarr.db` and `config.xml` (the API key, auth settings and port live there).
- **Do not restore a v4 backup zip from inside v7.** It would just be migrated forward again. Restore files into a 4.5.2 container.
- **Later minor upgrades are safe to roll back:** 7.1.0 and 7.1.1 add no migrations (latest is still `243`), so 7.0.3 ↔ 7.1.x share a schema ([7.1.1 migration dir](https://github.com/Radarr/Radarr/tree/v7.1.1.11035/src/NzbDrone.Core/Datastore/Migration)).

### 6. Is 7.0.3 the right target?

- **Yes.** 7.0.3.10918 (2026-11-16) is the current **stable** (`master`) release as of 2026-12-15, per the Servarr update API (`/v1/update/master/changes` → `7.0.3.10918`) and [GitHub releases](https://github.com/Radarr/Radarr/releases/tag/v7.0.3.10918). The previous stable was 6.4.4.10685.
- **Newer, but pre-release only (`develop`):**
  - [7.1.0.10948](https://github.com/Radarr/Radarr/releases/tag/v7.1.0.10948) (2026-11-23)
  - [7.1.1.11035](https://github.com/Radarr/Radarr/releases/tag/v7.1.1.11035) (2026-12-07): H.266/VVC parsing, updater-race fixes, Flood post-import tags, and more; no schema change
  - Do not target these.

### 7. Bazarr 1.2.1 with Radarr 5/6/7

- **Bazarr 1.2.1 calls only:**
  - `GET /api/system/status`, which falls back to `/api/v3/system/status`
  - `/api/v3/qualityprofile` (reads `language.name`)
  - `/api/v3/tag`
  - `/api/v3/movie` (reads `movieFile.{path,size,id,sceneName,languages,mediaInfo.videoCodec,audioCodec}`, `qualityProfileId`, `tags`)
  - `/api/v3/rootfolder`, `/api/v3/filesystem`, `/api/v3/command`
  - SignalR `/signalr/messages?access_token=<key>`

  Sources: [info.py](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/radarr/info.py), [sync/utils.py](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/radarr/sync/utils.py), [sync/parser.py](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/radarr/sync/parser.py), [signalr_client.py](https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/app/signalr_client.py).
- **All of these are still in 7.0.3:**
  - `QualityProfileResource.Language` ([QualityProfileResource.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/Profiles/Quality/QualityProfileResource.cs))
  - `MovieResource.MovieFile` ([MovieResource.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/Movies/MovieResource.cs))
  - `MovieFileResource.Languages`, `SceneName` and `MediaInfo` ([MovieFileResource.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/MovieFiles/MovieFileResource.cs))
  - the `?apikey=` and `access_token` query keys
  - the hub at `/signalr/messages` ([Startup.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Host/Startup.cs))
- **Version detection:** Radarr 4.5.2 already has no legacy `/api/system/status`, so Bazarr already takes the fallback path today. `is_legacy()` checks only `0.` and `is_deprecated()` only `0.`/`3.`, so `7.x` is treated as current. **UNCONFIRMED:** the exact v7 response to the legacy probe. Either way Bazarr 1.2.1 ends up on the v3 API (any non-JSON response, or JSON without `version`, makes it fall back or return `'unknown'`).
- **Known Bazarr-side issues:**
  - **Profile sync crash.** `KeyError: 'language'` when `/api/v3/qualityprofile` returns a profile with no `language`; Radarr omits null fields (`WhenWritingNull`, both in 4.5.2 and 7.0.3, [STJson.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Common/Serializer/System.Text.Json/STJson.cs)). Reported against Radarr 5.22 ([bazarr#2932](https://github.com/morpheus65535/bazarr/issues/2932)) and fixed in **Bazarr 1.5.2** ([71cd0c8](https://github.com/morpheus65535/bazarr/commit/71cd0c80c7e99b079aa7abee573bc6e959dbcf18)). **UNCONFIRMED** what makes a profile's language null, so whether this install would hit it is unknown.
  - **"Original" language.** Since Radarr 6, new profiles default to language "Original", which Bazarr 1.2.1 would read as an audio-language name. **UNCONFIRMED** effect; it only matters for profiles created after the upgrade.
- **No Bazarr source or doc gives a minimum Bazarr version for Radarr v5+.** Verdict: source-compatible; runtime UNCONFIRMED. Verify with Bazarr → System → Tasks → "Sync with Radarr" and check the Bazarr log.
- **⚠ Allowed Hosts:** if you set it, include the host Bazarr uses (Bazarr → Settings → Radarr → Address). Otherwise every Bazarr call gets rejected by host filtering.

### 8. Other gotchas

- **Cleanup script (`.utils/cleanup/cleanup_downloads.py`): works unchanged.**
  - `GET /api/v3/system/status` with `X-Api-Key` still exists ([SystemController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/System/SystemController.cs)).
  - `GET /api/v3/history?pageSize=1000&eventType=3`:
    - 4.5.2 read `eventType` as a generic paging filter ([R@v4.5.2.7388 HistoryController.cs](https://github.com/Radarr/Radarr/blob/v4.5.2.7388/src/Radarr.Api.V3/History/HistoryController.cs), [RequestExtensions.cs](https://github.com/Radarr/Radarr/blob/v4.5.2.7388/src/Radarr.Http/Extensions/RequestExtensions.cs)).
    - v7 binds it explicitly (`[FromQuery(Name = "eventType")] int[] eventTypes`), and `pageSize` binds through `PagingRequestResource`, with no size cap ([HistoryController.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Api.V3/History/HistoryController.cs), [PagingResource.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/Radarr.Http/PagingResource.cs)).
    - `3 = DownloadFolderImported` in both versions ([History.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/History/History.cs)).
  - **Response:** `records[]`, `downloadId`, and `data.droppedPath` are unchanged. The `DroppedPath` key is written on import ([HistoryService.cs#L207](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/History/HistoryService.cs#L207)), and dictionary keys are camelCased in both versions ([STJson.cs](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Common/Serializer/System.Text.Json/STJson.cs)).
  - **Already true before the upgrade, not caused by it:** the script reads only the newest 1000 imports (no paging). The `downloadId` match never hits, because it holds the torrent hash, not the folder name.
  - **Allowed Hosts risk:** the default `RADARR_URL=http://localhost:7878` is always allowed. A LAN IP or other host must be in Allowed Hosts. Otherwise the status check gets HTTP 400, Radarr verification is disabled, and with `--verify-import` orphaned folders are reported "not imported" and skipped. That fails safe.
- **qBittorrent:** the minimum is still WebAPI ≥ 1.5 (qBittorrent 3.2.4) ([QBittorrent.cs TestConnection](https://github.com/Radarr/Radarr/blob/v7.0.3.10918/src/NzbDrone.Core/Download/Clients/QBittorrent/QBittorrent.cs)), so the repo's `linuxserver/qbittorrent:14.3.9` base is fine. The qBittorrent 5.2.0-beta login 403 ([#11339](https://github.com/Radarr/Radarr/issues/11339)) does not apply here.
- **Jackett/Torznab:** no Jackett-specific change. The `/all` endpoint has been unsupported since 4.0 ([FAQ](https://wiki.servarr.com/radarr/faq#jackett-all-endpoint)). v5 adds more Torznab indexer flags, and migration 233 renames the `hdB_Internal`/`ahD_Internal` flags to `g_Internal`. v7 page-size logic gives the same 100 with Jackett (§2).
- **Remote path mappings:** `/downloads` is mounted identically in qBittorrent and Radarr, so none should be needed. Any that exist must pass the new validation (§2).
- **Custom formats and quality profiles:** see `MinUpgradeFormatScore` (default 1) and the delay-profile CF bypass. Restrictions are now Release Profiles; Release Profiles can now be tied to one indexer (`IndexerId`) and enabled or disabled.
- **Lists:** the global sync interval is gone (per-list now). The StevenLu URL was updated by migration 241. Simkl and Trakt Smart lists are new.
- **Metadata refresh load:** migration 243 forces a TMDB metadata refresh of every movie at the next refresh task. Expect a long first refresh.
- **Organizr:** **UNCONFIRMED** whether Forms-auth cookies work inside an Organizr iframe. If the iframe stops loading, check whether the cookie's `SameSite` setting is the cause, or use "Disabled for Local Addresses" with the Organizr host in Allowed Hosts.
- **Docker networking with "Disabled for Local Addresses":** containers on the Compose bridge (Bazarr) arrive from 172.x addresses, which count as local. **UNCONFIRMED:** with Docker's userland proxy, published-port clients may also appear as the bridge gateway (local). If 7878 is ever exposed to the WAN, use `Enabled`.

---

## Rest of the stack


As of 2026-12-15. Sonarr and Radarr themselves are out of scope here. Classes: **(a)** must upgrade in the same pass (coupled), **(b)** worth doing alongside (low risk, stale), **(c)** separate issue (risky/independent), **(d)** leave alone.

| Service | Pinned | Latest stable | Coupled to #18? | Class | Reason |
|---|---|---|---|---|---|
| bazarr | `linuxserver/bazarr:1.2.1` | `1.6.3` (`v1.6.3-ls377`) | Soft: 1.2.1 already works with Sonarr v4 and (by code reading) Radarr 7, but needs a restart after Sonarr goes v3→v4 | **(b)**, strongly | Multiple critical/high CVEs in 1.2.1 incl. unauthenticated file read; #18 already re-tests Bazarr, so do it there; one-way DB/config migration |
| jackett | `linuxserver/jackett:0.24.2508` | `0.25.164` (lsio) / `v0.25.176` upstream | No | **(b)** | 3.5 months of stale indexer definitions; only core change is .NET 10 inside the image; removes a confounder from #18's indexer tests |
| flaresolverr | `ghcr.io/flaresolverr/flaresolverr:v3.4.6` | `v3.5.2` | No | **(b)** | Turnstile solving, newer Chromium; no breaking changes listed |
| firefox | `jlesage/firefox:v24.05.1` | `v26.11.3` (Firefox 160) | No | **(b)** | Firefox 125.0.3 from Apr 2024, used to browse torrent sites; no breaking changes for this setup |
| qbittorrent base | `lscr.io/linuxserver/qbittorrent:14.3.9` (= qBittorrent 4.3.9 / libtorrent 1.2.14, Ubuntu 20.04, last built 2022-01-06) | `5.3.1` (lt 2.1.3); lt-1.2 build `5.3.1-libtorrentv1` (`libtorrentv1-5.3.1_v1.2.20-ls149`) | Order only: Sonarr 4 / Radarr 7 work with 4.3.9 and 5.x; the *current* Sonarr 3.0.10 / Radarr 4.5.2 break on qBittorrent 5.x | **(c)**, right after #18 | One-way config migration, Dockerfile rewrite (base is now Alpine, `apt` fails), tracker-whitelist question; must not go before #18. Unblocks #20 |
| VueTorrent | build arg `1.5.11` (ignored: no `ARG` in Dockerfile, which fetches `releases/latest`) | `v2.38.0` (last 1.x: v1.8.0) | No | **(c)**, with qBittorrent | No VueTorrent release supports qBittorrent <4.4, so every rebuild ships an unsupported 2.x UI on 4.3.9; fix the pin as part of the qBittorrent issue. Don't rebuild the qbittorrent image during #18 |
| organizr | `organizr/organizr` (floating `latest`; app code pulled from `v2-master` at every start) | Organizr 2.1.5000 (2026-05-19); image rebuilt 2026-11-20 | No (uses `/api/v3`, which Sonarr 4 / Radarr 7 still serve) | **(d)** | Already tracks latest on every restart; pinning is a separate decision |
| wireguard | `lscr.io/linuxserver/wireguard:latest` (floating) | n/a | No | **(d)** | Covered by #17 (Gluetun). Don't pull it in this pass (see gotcha) |
| cleanup script deps | `qbittorrent-api>=2024.1.59`, `requests>=2.31.0`, `python-dotenv>=1.0.0`, `tqdm>=4.66.0` | 2026.11.0 / 2.34.2 / 1.2.4 / 4.70.1 | Script calls Sonarr/Radarr `/api/v3/history?eventType=3`; still valid (already a #18 check item) | **(d)** | Floors, not pins; nothing breaks. Optional: raise `requests` floor to `>=2.32.4` |
| root `Dockerfile` | `alpine:3.20` (dependabot placeholder, not built or used) | alpine 3.25 | No | **(c)** | Fold into the dependabot rework below; Alpine 3.20 is EOL (2026-04-01) but the file runs nothing |
| dependabot config | `docker` ecosystem at `/` and `.docker/vuetorrent` | — | No | **(c)** | Doesn't cover `docker-compose.yml` at all; likely paused (PR #15 open since 2024-08); auto-merge workflow needs thought before widening coverage |
| dependabot PR #15 | `14.3.9` → `20.04.1` | — | No | **(b)** | `20.04.1` is a 2021 mis-tag of the same 4.3.9 build; close it (also un-pauses dependabot) |
| CLAUDE.md drift | says `jackett:0.24.338` | compose: `0.24.2508` | Yes (#18 already edits CLAUDE.md versions) | **(a)** | Same file, same commit; fix the Jackett line (and any versions bumped here) |

Net for #18's pass: **(a)** CLAUDE.md only; **(b)** Bazarr → 1.6.3, Jackett → 0.25.x, FlareSolverr → v3.5.2, Firefox → v26.11.3, close PR #15; **(c)** qBittorrent + VueTorrent (strictly *after* #18), dependabot rework; **(d)** Organizr, WireGuard (#17), cleanup deps.

### Cross-cutting gotchas for the implementer

- **Pull only what you mean to upgrade.** `wireguard` and `organizr` are floating tags. A bare `docker-compose pull` / `docker-compose up -d --pull always` would also update the VPN container, and recreating `vpn` recreates every `network_mode: service:vpn` container (qbittorrent, jackett, flaresolverr, firefox). Use `docker-compose pull sonarr radarr bazarr …` and `docker-compose up -d <services>`.
  - The linuxserver wireguard image removed its iptables-legacy shim on 15.07.25 (https://docs.linuxserver.io/images/docker-wireguard/). The kill switch in `docs/vpn.md` is `PostUp` iptables rules. If the running container predates that, an accidental pull changes the iptables backend under the kill switch. Effect UNCONFIRMED; just don't do it in this pass (#17 replaces it anyway).
- **Restart order:** Sonarr and Radarr first, let their migrations finish, then Bazarr (it picks its Sonarr SignalR client once at startup, see Bazarr section).
- **Backups:** `./run-backup.sh` already covers `${ROOT}/config` (incl. bazarr, jackett, firefox). Bazarr's migration is one-way, same as Sonarr/Radarr; rollback = restore.
- **Dependabot will not tell you about any of the compose images** (see Dependabot section), so versions below are hand-checked.

### Interaction with #17 (Gluetun)

##17 has no body yet (`gh issue view 17`: title "Switch to Gluetun", no description or comments), so this is about what the switch will touch, not a plan.

- **What moves:** the four `network_mode: service:vpn` services (qbittorrent, jackett, flaresolverr, firefox) and the ports published on `vpn` (51820/udp, 8112, 55909 tcp+udp, 9117, 5800, 8191; plus 9696 once #16 lands). Gluetun uses the same pattern: `network_mode: "service:gluetun"`, ports published on the gluetun service (https://github.com/qdm12/gluetun-wiki/blob/main/setup/connect-a-container-to-gluetun.md).
- **Keep the service name `vpn`** when switching. #16 and #20 hard-code `http://vpn:8112` / `http://vpn:9696`, and Sonarr/Radarr's qBittorrent download client and Jackett Torznab URLs point at it. Renaming means re-editing those after #18 has just been re-verified. (Recommendation, not a sourced fact.)
- **Kill switch / LAN routing / DNS move into Gluetun's own firewall**, replacing the `PostUp` iptables lines in `docs/vpn.md`. How Gluetun resolves Docker container names (the #16 `extra_hosts: host-gateway` workaround for `sonarr`/`radarr`) and how LAN subnets are allowed (`FIREWALL_OUTBOUND_SUBNETS`) were not verified here: UNCONFIRMED, research in #17.
- **Does upgrading the VPN-side services now make #17 easier or harder?**
  - jackett, flaresolverr, firefox: neither. Their images don't care which container owns the network namespace. Upgrading them now is mildly *easier* for #17: any breakage after the switch is then the VPN, not a version change.
  - qbittorrent: the one with real interplay. The incoming port 55909 is a static forward in the WireGuard config; Gluetun's provider port forwarding can push a changing port into qBittorrent via its WebUI API. Any such hook talks to the qBittorrent WebAPI. The 5.x session changes (cookie name includes the port from 5.2.0, `Sec-Fetch-Site` cross-site checks from 5.3.0) could affect it; whether #17 will use provider port forwarding at all is UNCONFIRMED. Keep the qBittorrent upgrade and the Gluetun switch as separate steps so a tracker/port problem has one cause.
  - Doing #17 after #18 means re-running #18's connection tests (indexers, download client) once more; doing #17 first means #18 can't tell VPN breakage from *arr breakage. #18 first, then #17, is the cleaner order.

---

### Bazarr

Primary sources gathered by a research sub-agent, advisories list re-checked via `gh api repos/morpheus65535/bazarr/security-advisories` today.

- **Pinned / latest:** `1.2.1` → latest stable **v1.6.3** (2026-12-13); v1.6.4-beta.1 is pre-release (https://github.com/morpheus65535/bazarr/releases/tag/v1.6.3).
  - Plain `1.6.3` is a valid lsio tag; immutable form is `v1.6.3-ls377`. No `1.6` / `1` floating tags (https://hub.docker.com/v2/repositories/linuxserver/bazarr/tags?page_size=100).
  - Plain `X.Y.Z` lsio tags move between `-lsNNN` rebuilds (e.g. `1.2.1` went through `v1.2.1-ls194`…`ls200`). Use `v1.6.3-ls377` if you want an immutable pin.
- **Sonarr v4:** 1.2.1 already works. The fix that stops calling the removed `/api/v3/languageprofile` landed in **1.1.3** (#1998, commit ea5bf9a: https://github.com/morpheus65535/bazarr/issues/1998, https://github.com/morpheus65535/bazarr/commit/ea5bf9ad072c73874fcf39fef45f6fc718a4e616). No official "minimum Bazarr for Sonarr v4" statement exists: UNCONFIRMED as an official minimum.
- **Radarr v5–v7:** no upstream note sets a minimum. By code reading, 1.2.1 and 1.6.3 use `/api/v3` for anything not `0.x`, and the movie parser guards every optional field (https://github.com/morpheus65535/bazarr/blob/v1.2.1/bazarr/radarr/sync/parser.py, https://github.com/morpheus65535/bazarr/blob/v1.6.3/bazarr/radarr/info.py). Works-with-Radarr-7 is **UNCONFIRMED** by upstream; #18's checklist already says so.
- **Gotcha: restart Bazarr after Sonarr goes v3→v4.** It picks the legacy (v3) or new SignalR client once at startup based on Sonarr's version (https://github.com/morpheus65535/bazarr/blob/v1.6.3/bazarr/app/signalr_client.py). Without a restart, live updates from Sonarr stay on the wrong client.
- **Security (main reason to bump):**
  - CVE-2023-50264 unauthenticated arbitrary file read via `/system/backup/download`; CVE-2023-50265 file read via swaggerui static; CVE-2023-50266 blind SSRF. All fixed in 1.3.1 (https://securitylab.github.com/advisories/GHSL-2023-192_GHSL-2023-194_bazarr/, https://nvd.nist.gov/vuln/detail/CVE-2023-50264).
  - CVE-2024-40348 swaggerui path traversal, fixed 1.4.4 (https://github.com/advisories/GHSA-v64x-66h7-9cfg).
  - 2026 advisories (https://github.com/morpheus65535/bazarr/security/advisories): GHSA-jcpg-cp8q-738f critical auth bypass → RCE (≤1.6.1-beta.15); GHSA-2876-64fx-p4m9 / CVE-2026-130156 critical path traversal read/write (≤1.6.3-beta.10); GHSA-mpj5-vvxw-pvr4 and GHSA-2p5v-r635-q9hv high file deletion (the latter works unauthenticated with the default `auth.type=None`); GHSA-9vfg-76hq-g7cw high command injection via post-processing. Whether each 2026 bug's code exists in 1.2.1 is UNCONFIRMED; their ranges cover it.
  - Still open in 1.6.3: three mediums published today (GHSA-8gf8-24fh-m9f6 open redirect, GHSA-42qv-6v4m-5r9w CSRF→blind SSRF, GHSA-jgpq-3ghf-jr77 regex DoS), fixed only in 1.6.4-beta.1. Bump to 1.6.4 when it goes stable.
  - Set form auth in Bazarr after upgrading; several of these are worse with auth off. Bazarr is published on 6767 outside the VPN.
- **Migrations, 1.2.1 → 1.6.3 (direct jump works in code; not documented upstream: UNCONFIRMED):**
  - 1.3.0: peewee → SQLAlchemy + alembic; migrations run automatically at start and upgrade a pre-1.3 DB in place (https://github.com/morpheus65535/bazarr/releases/tag/v1.3.0, https://github.com/morpheus65535/bazarr/blob/v1.6.3/migrations/versions/dc09994b7e65_.py). Earlier pre-1.3 migration bug #2430 (missing `originalFormat`/`mustNotContain`) is fixed by migration `452dd0f0b578`.
  - 1.4.0: `config.ini` → `config.yaml`, auto-converted only if `config.yaml` doesn't already exist (https://github.com/morpheus65535/bazarr/releases/tag/v1.4.0, https://github.com/morpheus65535/bazarr/blob/v1.6.3/bazarr/app/config.py). Check for a stray `config.yaml` in `${ROOT}/config/bazarr/config/` before starting.
  - 1.5.0: bind to a host LAN IP crashes in Docker (`Errno 99`); keep IP `0.0.0.0` (https://github.com/morpheus65535/bazarr/issues/2804).
  - 1.5.3–1.5.6: Sonarr/Radarr webhook refactor and a required "hostname" setting for webhooks. Only matters if Connect → Bazarr webhooks are configured (https://github.com/morpheus65535/bazarr/releases/tag/v1.5.3, https://github.com/morpheus65535/bazarr/releases/tag/v1.5.6).
  - 1.6.0: custom scoring removed; config cleaned up. 1.6.3: `missing_subtitles` columns dropped.
  - No downgrade path stated (UNCONFIRMED); in practice rollback = restore backup.
  - Providers removed along the way: OpenSubtitles.org (1.5.5; .com remains), subdivx (1.5.6), Podnapisi (1.6.0), Subs4Free/Subs4Series (1.6.3), Argenteam/tusubtitulo (1.5.3); Gestdown renamed Subvault with auto-migration (1.6.3). Re-check enabled providers.
  - Python bumps (3.7 dropped 1.4.0; 3.8/3.9 dropped 1.6.0) don't matter: lsio image ships its own (Alpine 3.23 base: https://github.com/linuxserver/docker-bazarr/blob/master/Dockerfile).
- **Post-upgrade checks:** `config.yaml` exists with IP `0.0.0.0`; System → Status shows a migration revision; providers list; Sonarr/Radarr connection tests; SignalR "connected" in the log.

### Jackett

- Pinned `linuxserver/jackett:0.24.2508`; plain tag exists, same digest as `v0.24.2508-ls15`, pushed 2026-09-01 (https://hub.docker.com/v2/repositories/linuxserver/jackett/tags?name=0.24.2508; upstream https://github.com/Jackett/Jackett/releases/tag/v0.24.2508).
- Latest: lsio `0.25.164` / `v0.25.164-ls66` (2026-12-14: https://github.com/linuxserver/docker-jackett/releases); upstream `v0.25.176` (2026-12-15: https://github.com/Jackett/Jackett/releases).
- 0.24 → 0.25 boundary is `v0.25.8` (2026-11-20); the only core change is "core: bump to .NET 10 (#17281)" (https://github.com/Jackett/Jackett/releases/tag/v0.25.8). The lsio image bundles the runtime; nothing to do on the host. Everything else is daily indexer-definition fixes.
- lsio image: Alpine 3.24. In-container self-update (`AUTO_UPDATE`) is opt-in and not set in our compose, so the pin holds (https://docs.linuxserver.io/images/docker-jackett/).
- Coupling: none. Torznab from Sonarr 4 / Radarr 7 is unchanged. #16 adds Prowlarr alongside and eventually retires Jackett; still worth bumping now because #18 runs indexer connection tests, and stale definitions are the usual cause of indexer failures.
- Gotcha: recreating `jackett` alone is fine; it doesn't recreate `vpn`.
- Drift: CLAUDE.md says `jackett:0.24.338`; compose says `0.24.2508`. README's Jackett snippet says `linuxserver/jackett:latest`. Image is referenced without `lscr.io/` (Docker Hub), unlike wireguard/qbittorrent; harmless.

### FlareSolverr

- Pinned `v3.4.6` (2025-11-29) → latest **v3.5.2** (2026-09-12) (https://github.com/FlareSolverr/FlareSolverr/releases; same tags on Docker Hub and ghcr).
- Changelog (https://github.com/FlareSolverr/FlareSolverr/blob/master/CHANGELOG.md): 3.5.0 Turnstile challenge solving, log formatting, dependency bumps, "reverted the base image & Python changes"; 3.5.2 newer Chromium, configurable challenge wait timeout, disables a "Local Network Access" popup that was breaking solves, cookie timing fix. Nothing labelled breaking; no env vars removed.
- Coupling: none (Jackett → FlareSolverr at `localhost:8191` inside the VPN namespace). Helps #18's indexer tests if any indexer is Cloudflare-fronted.
- Minor: `PUID`/`PGID` env vars in compose are not used by this image (UNCONFIRMED from docs, harmless).

### Firefox (jlesage)

- Pinned `v24.05.1` (2024-05-02, Firefox 125.0.3) → latest **v26.11.3** (2026-11-26; Firefox 160.0 since v26.11.1) (https://github.com/jlesage/docker-firefox/releases, https://hub.docker.com/r/jlesage/firefox/tags).
- Tag scheme `vYY.MM.N`: dependabot would read the yearly roll as a semver *major* (24 → 26) and same-year releases as minor, which the auto-merge workflow would merge.
- Breaking-ish changes in between (all from the release notes above):
  - baseimage 4.6.3 (v24.07.1): web authentication support added (opt-in).
  - baseimage 4.10.1 (v25.12.1): option to restrict web/VNC to localhost; static DH params file support removed (only matters with custom TLS).
  - baseimage 4.12.5/4.12.6 (v26.07.x): read-only FS support requires `/run` as tmpfs (we don't run read-only); TigerVNC/noVNC updated.
  - Nothing requires a config change for the current compose (`USER_ID`, `GROUP_ID`, `TZ`, `KEEP_APP_RUNNING`, `/config`).
- Gotcha: Firefox migrates the profile in `${ROOT}/config/firefox` forward; going back to 125 after running 160 is unsupported (Firefox profile downgrade protection; UNCONFIRMED for this image specifically). Backup covers it, minus caches (#22).
- Security: 2.5 years of Firefox security releases missed; the browser is used to visit torrent sites. No web auth on port 5800 (LAN-only via the vpn container). Enabling `WEB_AUTHENTICATION` is optional.
- Coupling: none.

### qBittorrent and VueTorrent

Primary sources gathered by a research sub-agent. Tags re-checked on Docker Hub today.

**What is pinned**
- `lscr.io/linuxserver/qbittorrent:14.3.9` is qBittorrent **4.3.9**: the Ubuntu PPA version `1:4.3.9.99~202110311443-…~ubuntu20.04.1`, with the epoch flattened into "14". It ships libtorrent 1.2.14, Qt 5.12.8, OpenSSL 1.1.1f on Ubuntu 20.04. Last built as ls166 on 2022-01-06, the "Deprecate unstable branch" release; the image moved to Alpine three days later. Sources: https://github.com/linuxserver/docker-qbittorrent/releases/tag/14.3.9.99202110311443-7435-01519b5e7ubuntu20.04.1-ls166, and Docker Hub `tags?name=14.3.9`.
- Pinned in commit f9d11f3 "fix: use qbittorrent 4.3.9 (libtorrent 1.2)" (Aug 2024). Before that the repo ran 4.6.5 (lt 2.0).
- **Dependabot PR #15 (`20.04.1`) is bogus.** The `20.04.1` tag was pushed 2021-11-29: a mis-tag of the same 4.3.9 build, with the "ubuntu20.04.1" suffix parsed as a version (https://hub.docker.com/v2/repositories/linuxserver/qbittorrent/tags/20.04.1). Close #15 and add a dependabot `ignore`.

**Latest**
- qBittorrent **5.3.1** (2026-11-24: https://www.qbittorrent.org/news). The lsio `latest` / `5.3.1` tags build against libtorrent **2.1.3**, on Alpine 3.24 with a static `qbittorrent-nox`, amd64/arm64 only (https://github.com/linuxserver/docker-qbittorrent/blob/master/Dockerfile).
- **lsio still maintains a libtorrent 1.2 build:** `5.3.1-libtorrentv1`, immutable form `libtorrentv1-5.3.1_v1.2.20-ls149` (pushed 2026-12-13; https://github.com/linuxserver/docker-qbittorrent/blob/master/readme-vars.yml). The `libtorrentv1` branch has existed since 31.10.22, so nothing ever required 4.3.9 specifically for libtorrent 1.2.
- Why lt 1.2: libtorrent 2.0 moved to memory-mapped disk I/O (https://github.com/arvidn/libtorrent/blob/RC_2_0/docs/upgrade_to_2.0.rst). qBittorrent news for 5.3.x still says "A version based on the 1.2.x series is still provided".
- Tracker whitelists: qBittorrent's peer_id and User-Agent encode only the qBittorrent version, not the libtorrent version (`sessionimpl.cpp`, https://github.com/qbittorrent/qBittorrent/blob/release-5.3.1/src/base/bittorrent/sessionimpl.cpp). Whether the user's trackers allow 5.3.x is **UNCONFIRMED**; check each tracker's client rules.

**Security of 4.3.9** (WebUI-only, Linux)
- CVE-2024-51774: HTTPS certificate validation failures were ignored. Fixed in 5.0.1. Applies on Linux to RSS, search plugins, GeoIP and torrent URL downloads; only the Python-installer part is Windows-only (https://nvd.nist.gov/vuln/detail/CVE-2024-51774).
- CVE-2023-30801: default admin/adminadmin credentials, fixed 4.6.1. Only matters if the password was never changed (https://nvd.nist.gov/vuln/detail/CVE-2023-30801).
- WebUI hardening without CVE IDs (https://www.qbittorrent.org/news):
  - 4.4.4: WebAPI HTTP method restriction, against CSRF via GET.
  - 5.1.2: WebAPI/RSS/Search security fixes.
  - 5.2.1: SSRF via redirects.
  - 5.3.0: auth bypass via `X-Forwarded-For` spoofing, plus `Sec-Fetch-Site` checks.
  - Details UNCONFIRMED.
- The base OS is EOL: Ubuntu 20.04 standard support ended 2025-05-31, and OpenSSL 1.1.1 has been EOL since 2023-09 (https://endoflife.date/ubuntu, https://endoflife.date/openssl). The image's libssl predates the CVE-2022-0778 fix (https://ubuntu.com/security/CVE-2022-0778). Whether the Dockerfile's `apt install` upgrades libssl is UNCONFIRMED; `dpkg -l libssl1.1` in the built image would settle it.
- Port 8112 is published on `vpn`, so the WebUI is reachable from the LAN.

**VueTorrent**
- The Dockerfile bug: compose passes `VUETORRENT_VERSION=1.5.11`, but the Dockerfile never declares `ARG VUETORRENT_VERSION`. It downloads `releases/latest` via the GitHub API and takes `.assets[0]`. Every rebuild therefore installs the newest release: currently **v2.38.0** (2026-12-04), whose only asset is `vuetorrent.zip`, so `.assets[0]` works today but is fragile.
- **VueTorrent supports qBittorrent 4.4+ only**, and has said so since July 2022, so this covers 1.x too:
  - README badge "qBittorrent-4.4+" (https://github.com/VueTorrent/VueTorrent/blob/master/README.md).
  - Maintainer in https://github.com/VueTorrent/VueTorrent/issues/2186: "we don't support qBittorrent versions prior to 4.4".
  - Known breakage on 4.3.9: tag filter (#788, #577), Change Save Path (#2186).
- The zip layout is the same in 1.x and 2.x: `vuetorrent/public/...`, plus `version.txt` in 2.x. The Alternative WebUI path stays `/opt/vuetorrent`, the folder containing `public` (https://github.com/VueTorrent/VueTorrent/wiki/Installation).
- Last 1.x release: v1.8.0 (2023-10-08). v2.0.0 (2023-11-03) was a Vue 3 rewrite.
- Alternative: the official lsio mod, `DOCKER_MODS=ghcr.io/vuetorrent/vuetorrent-lsio-mod:2.38.0`, with WebUI path `/vuetorrent`. It has no 1.x tags and downloads at every container start, through the VPN here (wiki Installation).

**Migration gotchas, 4.3.9 → 5.3.1 (for the separate issue)**
- **The Dockerfile must be rewritten.** The base is now Alpine, so `apt update && apt install` fails. `curl` and `jq` are already in baseimage-alpine (https://github.com/linuxserver/docker-baseimage-alpine/blob/3.24/Dockerfile).
  - Declare `ARG VUETORRENT_VERSION` and download `https://github.com/VueTorrent/VueTorrent/releases/download/v${VUETORRENT_VERSION}/vuetorrent.zip`.
  - Busybox `unzip` availability is UNCONFIRMED; check at build.
- The config path is unchanged: `/config/qBittorrent/qBittorrent.conf`, with `XDG_CONFIG_HOME=/config` in both old and new images.
- **One-way config migration.** 5.x moves the `Preferences\WebUI\*` keys (Password_PBKDF2, AlternativeUIEnabled, RootFolder, HostHeaderValidation, ServerDomains…) to `WebUI\*` and deletes the old ones (`migrateWebUISettings`, https://github.com/qbittorrent/qBittorrent/blob/release-5.3.1/src/app/upgrade.cpp). Rolling back to 4.3.9 loses the password and the alt-UI path, so back up first (`./run-backup.sh`).
- `Meta/MigrationVersion` may already be 6, left over from the 2024 4.6.5 run, so some 5.x migrations are skipped. After the first start, check save path, listen port 55909 and categories (UNCONFIRMED impact).
- The password hash is PBKDF2 in both versions. If the password was never set, 4.6.1+ refuses the default and prints a temporary password on every start. That would break Sonarr/Radarr and `.utils/cleanup` auth.
- Session changes:
  - 5.2.0 adds the port to the session cookie name (one forced re-login).
  - 5.2.2 sets SameSite=Lax.
  - 5.3.0 adds `Sec-Fetch-Site` cross-site checks. Test any Organizr iframe of the WebUI (UNCONFIRMED).
- With the `libtorrentv1` tag, libtorrent goes 1.2.14 → 1.2.20, so resume data is not a concern.
- WebAPI 5.0 changes (https://github.com/qbittorrent/qBittorrent/blob/master/WebAPI_Changelog.md):
  - `torrents/pause` and `torrents/resume` are removed, replaced by `stop`/`start`.
  - States `pausedUP`/`pausedDL` become `stoppedUP`/`stoppedDL`.
  - The `paused` parameter on `torrents/add` becomes `stopped`.

**Why it must come after #18, not before**
- Sonarr v4.0.20.3014 and Radarr v7.0.3.10918:
  - Their only hard minimum is qBittorrent WebAPI 1.5 (qBittorrent 3.2.4), so 4.3.9 is fine.
  - They handle both `paused*` and `stopped*` states and choose stop vs pause by API version.
  - Source: `src/NzbDrone.Core/Download/Clients/QBittorrent/QBittorrent.cs` and `QBittorrentProxyV2.cs` at those tags, e.g. https://github.com/Sonarr/Sonarr/blob/v4.0.20.3014/src/NzbDrone.Core/Download/Clients/QBittorrent/QBittorrent.cs.
- The current Sonarr 3.0.10 and Radarr 4.5.2 **break on qBittorrent 5.x**:
  - They call the removed `pause`/`resume` endpoints.
  - They send `paused`.
  - They treat `stoppedUP`/`stoppedDL` as downloading, so torrents that finished seeding are never removed and unimported ones are never imported.
- Order: #18 → verify imports → qBittorrent upgrade → #20 (Cleanuparr supports only the latest qBittorrent: https://github.com/Cleanuparr/Cleanuparr/blob/main/docs/docs/3_supported-apps.mdx).
- **During #18, don't run `docker-compose build qbittorrent` or `up --build`.** It would bake in the latest VueTorrent again, and it is unrelated to #18.
- Cleanup script: `qbittorrent-api` 2026.11.0 supports qBittorrent 5.3.1, and the script only reads `torrents_info` and `content_path`. Fine either way.

**Open question for the user (from the research):** was 4.3.9 pinned for a specific tracker's client whitelist, or only for libtorrent 1.2? If only lt 1.2, use `5.3.1-libtorrentv1`.

### Organizr

- `organizr/organizr` with no tag (floating `latest`), image rebuilt 2026-11-20 (https://hub.docker.com/r/organizr/organizr/tags). The image doesn't contain Organizr: it fetches the latest commit of the `branch` env var (`v2-master`) on every start (https://github.com/Organizr/docker-organizr). So the app is already at latest after any restart: v2-master head is **2.1.5000** (2026-05-19, "URL validation to prevent SSRF", password-reset enumeration fix; https://github.com/causefx/Organizr/blob/v2-master/js/version.json). GitHub "releases" on causefx/Organizr stop at 1.90 (2019) and are irrelevant.
- Project status: active but slow (last v2-master commit 2026-05-19; docker-organizr base bumps through 2026-11). Not archived.
- Coupling: Organizr's Sonarr and Radarr homepage items use a vendored Kryptonit3 client that hard-codes `/api/v3/` for both `sonarr` and `radarr` (https://github.com/causefx/Organizr/blob/v2-master/api/vendor/kryptonit3/sonarr/src/Sonarr.php, `processRequest`). Sonarr 4 and Radarr 7 still serve `/api/v3`, so they should keep working; field-level changes in responses are UNCONFIRMED. If Organizr tabs iframe Sonarr/Radarr, the new mandatory login (#18) will show inside the iframe; whether the auth cookie works in an iframe (SameSite) is UNCONFIRMED. Check the homepage items and tabs after #18.
- Drift: `fpm=false` env is obsolete; the image now uses the PHP unix socket exclusively (https://github.com/Organizr/docker-organizr). Harmless.
- Class (d): it already updates itself on restart; pinning would be a separate decision (it can't be done by image tag anyway).

### WireGuard (`vpn`)

- `lscr.io/linuxserver/wireguard:latest`, floating. **Covered by #17 (Gluetun)**; not researched for upgrade per instruction. See "Cross-cutting gotchas" and "Interaction with #17".
- `wg/docker-compose.yml` is a separate test template (wireguard `latest`, `alpine:3.15` client, `jackett:v0.22.207-ls444`). Not in dependabot's scan path and not deployed; leave it, or delete it in #17.

### Cleanup script Python deps (`.utils/cleanup/requirements.txt`)

- Floors only: `qbittorrent-api>=2024.1.59` (latest 2026.11.0), `requests>=2.31.0` (2.34.2), `python-dotenv>=1.0.0` (1.2.4), `tqdm>=4.66.0` (4.70.1) (https://pypi.org/project/qbittorrent-api/, https://pypi.org/project/requests/, https://pypi.org/project/python-dotenv/, https://pypi.org/project/tqdm/). Latest releases of the first three need Python ≥3.10; on an older host Python, pip just resolves older versions that still meet the floors.
- `setup.sh` runs `pip install -r requirements.txt` without `-U`, so an existing venv keeps whatever it first installed.
- qbittorrent-api: "qBittorrent version checking for an endpoint's existence/features is automatically handled", and it advertises support up to qBittorrent 5.3.1 (https://pypi.org/project/qbittorrent-api/). The script only uses `auth_log_in` and `torrents_info` (`save_path`, `content_path`), which exist on 4.3.9. If qBittorrent is later upgraded, `content_path` behaviour should be re-checked (UNCONFIRMED).
- Sonarr/Radarr coupling: the script calls `GET /api/v3/system/status` and `GET /api/v3/history?pageSize=1000&eventType=3`, matching `downloadId` / `data.droppedPath`. On current Sonarr and Radarr `develop`, `/api/v3/history` still takes `eventType` (as an int array) and `3` is still `DownloadFolderImported` in both (https://github.com/Sonarr/Sonarr/blob/develop/src/Sonarr.Api.V3/History/HistoryController.cs, https://github.com/Sonarr/Sonarr/blob/develop/src/NzbDrone.Core/History/EpisodeHistory.cs, https://github.com/Radarr/Radarr/blob/develop/src/Radarr.Api.V3/History/HistoryController.cs, https://github.com/Radarr/Radarr/blob/develop/src/NzbDrone.Core/History/History.cs). Checked on `develop`, not on the v4.0.20 / v7.0.3 tags. #18 already has "`--dry-run --verify-import` still finds import history" as a check; nothing to add. Note it only looks at the newest 1000 import records.
- Security: `requests` CVE-2024-35195 (fixed 2.32.0) and CVE-2024-47081 (`.netrc` credential leak, fixed 2.32.4) are allowed by the floor (https://github.com/psf/requests/blob/main/HISTORY.md). Low relevance for a script talking to localhost. Optional one-line floor bump to `requests>=2.32.4`.
- Dependabot: no `pip` ecosystem entry for `.utils/cleanup`.

### Dependabot

- `.github/dependabot.yml` has `package-ecosystem: "docker"` for `/` and `.docker/vuetorrent`, plus github-actions.
- **The compose file is not covered.** The `docker` ecosystem scans Dockerfiles (and Kubernetes/Helm manifests); Docker Compose is a separate ecosystem, `docker-compose` (https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories). In `/` it only sees the placeholder root `Dockerfile` (`FROM alpine:3.20`, commit 20bc9b9 "Do I need something here?"). Evidence: every dependabot PR (#1–#15) touched only alpine, the qBittorrent base or fetch-metadata; Jackett/FlareSolverr bumps were manual commits.
- **Dependabot is likely paused.** It pauses version updates when a repo has a dependabot PR open >90 days with no activity (https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/troubleshoot-dependency-security/dependabot-updates-stopped). PR #15 has been open since 2024-08-26 and no dependabot PR has been opened since; alpine 3.21+ was never proposed. Pause status itself is UNCONFIRMED (no API; check the banner on PR #15 or the repo's Dependabot settings). Closing/merging #15 or editing `dependabot.yml` reactivates it.
- Tag schemes under a future `docker-compose` entry: semver-parseable tags (`0.24.2508`, `1.2.1`, `v3.4.6`, `v24.05.1`) work. `latest` / untagged (wireguard, organizr) are ignored. Sonarr/Radarr majors would be proposed (and Sonarr 5 pre-releases are not proposed for a non-pre-release tag).
- **Auto-merge risk:** `.github/workflows/dependabot-auto-merge.yml` auto-merges every semver-minor and -patch PR. With compose coverage that includes Jackett (weekly), Bazarr 1.6.x→1.7 (DB migrations), firefox same-year bumps, Sonarr 4.0.x→4.1. Merging doesn't deploy (the host runs `docker-compose` by hand), so repo and host drift silently. Also: `pull_request_target` with `contents: write`. Worth a separate issue: add `docker-compose` ecosystem, `ignore` rules for sonarr/radarr majors and the libtorrent-1.2 qBittorrent pin, narrow auto-merge, delete the placeholder `Dockerfile`, close #15. Class (c).

### CLAUDE.md / compose drift

- CLAUDE.md "pinned versions (sonarr:3.0.10, radarr:4.5.2, jackett:0.24.338, etc)": jackett is `0.24.2508` in compose. #18 already updates versions in CLAUDE.md; fix Jackett (and any bumps from this audit) in the same edit.
- CLAUDE.md doesn't mention that VueTorrent's version arg is ignored (see qBittorrent section) or that wireguard/organizr float.
- Compose inconsistencies (no action needed for #18): `vpn` hard-codes `PUID=1000`/`TZ=Etc/UTC`, `qbittorrent` hard-codes `TZ=Europe/London` instead of `${TZ}`.
