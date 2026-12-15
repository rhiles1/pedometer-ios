# Data handling

[Privacy policy](https://bookrot-six.vercel.app/pedometer/privacy) · [Support](https://bookrot-six.vercel.app/pedometer/support)

Personal tracking reads iPhone steps through Core Motion. It does not read Apple Health or Watch data, GPS, contacts, heart rate or raw accelerometer streams. Steps, day-specific goals and history are kept in local SwiftData, with CloudKit disabled. The store directory is excluded from OS backups. Uninstalling can lose history that the phone can no longer retrieve.

An account is optional. With explicit cloud consent, Supabase Auth stores the Apple-linked account identity (and any email Apple supplies), and the app stores the selected shared name/photo and private timezone/goal settings. Auth sessions and the installation's per-account source proof are in ThisDeviceOnly Keychain storage. No service-role or Apple private key belongs in the app.

Joining or creating a group separately consents to sharing eligible daily phone totals, name and photo with current members. Eligibility starts on the join date, includes earlier same-day steps, and is clipped at group creation. Personal goals, authentication details and full private history are not shared with peers. Each group uses its fixed home timezone. Group scores are raw steps with no shared goal or prize.

Group summaries are deleted 30 days after their reporting interval ends. Leaving/removal deletes that membership's shared steps sooner. Minimal non-step membership tombstones reject stale writes. Profiles remain until edited/deleted; replaced or orphaned avatar bytes are removed through Storage API cleanup after a one-day grace period. Authorized peers may already have downloaded images; those copies cannot be recalled.

Account deletion is available in Profile. It revokes Apple authorization, deletes the Supabase Auth account, photo, settings and shared summaries, and deletes groups the account owns. A durable encrypted-token job supports retry after interruption. Local account data can be erased or retained under the old isolated identity; export it first if needed. No deletion is claimed successful until server cleanup returns success. Maintenance needs the deployment secrets and Vault configuration in BUILD_INSTRUCTIONS.md.

There is no advertising, tracking, analytics SDK, AI runtime, sale of data, or use of fitness measurements for marketing. Backend operators may have infrastructure logs; configure their retention and access before inviting real participants. Do not log tokens, invite codes, measurements or image metadata.

The app privacy manifest conservatively declares account-linked fitness, name, chosen photos, account/installation identifiers, provider-supplied email, and other settings solely for app functionality, with no tracking. Required-reason UserDefaults access is app-only storage (CA92.1). Verify declarations against the deployed Apple/Supabase settings and generated SDK privacy report before distribution. Reference: [Apple collected-data types](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacycollecteddatatypes/nsprivacycollecteddatatype) and [required API reasons](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype).
