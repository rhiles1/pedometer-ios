# Pedometer for iPhone

Track daily steps, set a personal goal and see how your week is going. Personal tracking works without an account. Sign in with Apple to join an invite-only walking group and compare daily or weekly totals.

<p align="center">
  <img src="docs/app-store/screenshots/01-today.png" width="29%" alt="Today with a seven-day step chart and progress toward the daily goal">
  <img src="docs/app-store/screenshots/02-history.png" width="29%" alt="History with daily totals and goal completion">
  <img src="docs/app-store/screenshots/03-import-history.png" width="29%" alt="History import options for recent phone data and older CSV files">
</p>

## Try the demo

Open [PedometerPOC.xcodeproj](PedometerPOC.xcodeproj) in Xcode, choose the **PedometerDemo** scheme and run it on an iPhone simulator with iOS 18 or later. The demo uses sample steps in memory and makes no cloud requests. The screenshots above show simulator data.

For live measurements, choose **PedometerPOC** on a physical iPhone and grant Motion & Fitness access. The simulator cannot measure steps. See the [build guide](docs/BUILD_INSTRUCTIONS.md) for signing, tests and optional Supabase setup.

## How step counts work

- **Daily totals.** Core Motion supplies the count for a time interval. SwiftData stores the latest total for that interval, so repeated readings do not double-count steps. A missing reading stays distinct from a measured zero.
- **Goals and streaks.** Set a custom goal or choose a preset. The app keeps the goal for each day and celebrates reaching it, doubling it and tripling it.
- **History.** Review your progress in Swift Charts. Recover recent days from the phone or import older records from CSV. Imported steps stay on the device and never affect group rankings.
- **Walking groups.** Members share eligible phone totals in a common group time zone. Supabase calculates rankings from accepted readings. Your personal target and full history stay private.

## Project guide

| Guide | What it covers |
| --- | --- |
| [Architecture](docs/ARCHITECTURE.md) | Sensor readings, local persistence, synchronization and group access |
| [Privacy](docs/PRIVACY.md) | Data stored on the phone, group sharing and account deletion |
| [Testing](docs/TEST_PLAN.md) | Swift tests, UI tests and local backend checks |
| [Device checklist](docs/DEVICE_TEST_CHECKLIST.md) | Physical step counting and synchronization between two accounts |

**Verification status.** End-to-end testing with two physical iPhones and separate accounts remains open. Simulator and local backend tests cover only part of that workflow.
