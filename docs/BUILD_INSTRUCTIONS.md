# Build and configuration

## Reproduce the simulator build

Requirements observed: macOS 26.5.2, Xcode 26.5 (17F42), iOS 26.5 SDK/runtime; XcodeGen 2.46.0 for regeneration. iOS deployment target is 18.0; iPhone family only. The checked-in project does not require XcodeGen to open/build.

1. Open `PedometerPOC.xcodeproj` in Xcode, choose the PedometerPOC scheme and an iPhone simulator.
2. Set `PEDOMETER_SIMULATOR_ID` to an available simulator UUID from `xcrun simctl list devices available`. Then run `./scripts/test_ios.sh`.
3. To regenerate after adding files: `xcodegen generate`. Supabase Swift is pinned exactly to 2.55.2; preserve the checked-in `Package.resolved`.
4. For synthetic UI exploration, select PedometerDemo and its Demo configuration. This is a separate `.demo` app with in-memory data and disabled cloud.

A no-signing device-SDK compile uses:

```sh
xcodebuild -project PedometerPOC.xcodeproj -scheme PedometerPOC \
  -destination 'generic/platform=iOS' -derivedDataPath build-device \
  build CODE_SIGNING_ALLOWED=NO
```

This is not a signed installation or physical-device test.

## Device signing

Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`. Supply your registered bundle identifier and development team. Enable Sign in with Apple for the registered identifier if you use accounts. Keep the local file out of version control.

## Optional hosted Supabase setup

Use a separate project for development. Review the migrations before applying them.

1. Authenticate Supabase CLI with `npx --yes supabase@2.117.0 login --no-browser -o pretty`, then `npx --yes supabase@2.117.0 link --project-ref YOUR_ACTUAL_PROJECT_REF` from this repository. These require your own account/project values.
2. Review and apply `supabase db push`. Seven ordered migrations create tables, RLS, functions, private avatars, retention and maintenance schedules. Do not reset an existing production database.
3. Enable the Apple Auth provider and configure the registered native bundle identifier as the client/audience. Match Apple Developer Sign in with Apple capabilities. See [Supabase Apple configuration](https://supabase.com/docs/guides/auth/social-login/auth-apple).
4. Set `SUPABASE_URL` and the **publishable** client key in ignored Local.xcconfig. For xcconfig URL syntax, use `https:/$()/YOUR_PROJECT.supabase.co`. Never place a service-role key in this app.
5. Populate a server-only ignored environment file from `supabase/functions/.env.example`. Apple lifecycle requires APPLE_CLIENT_ID (native app ID), APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY from an authorized Sign in with Apple key. Use a stable random 32-byte base64 DELETION_TOKEN_KEY and an independent random MAINTENANCE_SECRET. These are server secrets, not app configuration.
6. Run `supabase secrets set --env-file YOUR_IGNORED_SERVER_ENV_FILE`, then `supabase functions deploy delete-account` and `supabase functions deploy maintenance`.
7. Store `pedometer_maintenance_url` (the deployed maintenance function URL) and `pedometer_maintenance_secret` (same MAINTENANCE_SECRET) using Supabase Vault. The checked-in hourly cron job stays idle until both values exist. No secrets are embedded in committed cron SQL. Check actual cron/HTTP results and Edge logs after provisioning.
8. Rebuild the native app, sign in, give separate cloud/group consent, save a profile, and run the real-device checklist with two participants.

The Edge deletion function explicitly validates the bearer token using Supabase Auth `getUser`. `verify_jwt=false` is deliberate: the installed local Edge gateway rejected current asymmetric user JWTs before the handler. This does **not** mean anonymous deletion; HTTP negative tests verify rejection. Maintenance authenticates a dedicated scheduler secret and never accepts ordinary user tokens.

## Local backend tests

Docker Desktop and Supabase CLI are required. Run `./scripts/test_backend.sh`. It starts this project's local stack, applies migrations forward, serves Edge Functions using temporary test-only secrets, and runs Auth/PostgREST/Storage/Edge HTTP checks.

The Python harness refuses non-loopback API hosts. It creates synthetic local accounts, exercises authorization and snapshots, and deletes those accounts afterward. The cleanup tests use an explicitly synthetic pre-revoked Apple job; they do not claim to contact Apple. Other local data is not reset. `supabase stop` stops this project's stack when you finish.

For Edge type checking use Deno 2.1.4, matching the installed Edge runtime:

```sh
npx --yes deno@2.1.4 check --config supabase/functions/deno.json \
  supabase/functions/delete-account/index.ts supabase/functions/maintenance/index.ts
```

The checked-in version-4 lockfile is intentional; Deno 2.6 generated version 5, which this Edge runtime could not read. Dependency imports and transitive lockfile are pinned.


## Older-history import
On the iPhone open **History → Import history → Choose CSV file**. Review the date range and confirm import, then select **All** to browse old days. Prepare a UTF-8 file such as the following format (the values below are illustrative, not real measurements):

```csv
date,steps,timezone
2025-01-15,12500,America/New_York
2025-01-16,0,America/New_York
```

Use the app's fixed home timezone and dates older than its available recent Core Motion window. Optional extra export columns are ignored. Existing days are kept; conflicting duplicate dates, invalid totals/dates and recent dates reject the whole file. Imports stay local and cannot affect group standings. A Pedometer++ export may need its headers/date format converted; direct access to that app's database is not supported.
