# Testing

## iOS

Use `xcrun simctl list devices available` to find an iPhone simulator. Run the following from the project root on macOS.

```sh
export PEDOMETER_SIMULATOR_ID="YOUR_SIMULATOR_UUID"
./scripts/test_ios.sh
```

The [unit tests](../PedometerPOCTests) cover daily boundaries, persistence, goal changes, CSV validation, milestone receipts and queued updates. The [UI tests](../PedometerPOCUITests) exercise navigation in the simulator.

## Backend

Start Docker and run `./scripts/test_backend.sh` with the Supabase CLI and Python 3 installed. The harness uses synthetic accounts on the local stack. It exercises authorization, uploads, group membership, sync and cleanup. Stop the stack with `supabase stop` when finished.

## Physical devices

Use the [device checklist](DEVICE_TEST_CHECKLIST.md) to verify motion permissions, measured steps, Apple sign-in, cross-device rankings and deletion. Keep real account details and measurements out of test fixtures.
