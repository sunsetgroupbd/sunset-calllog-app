# Sunset

Flutter Android app for sending company-SIM call records and Android app-usage
statistics to the Sunset App Call Report API.

## API configuration

The app implements the Sunset App Activity contract supplied for this task.
The referenced `docs/sunset-app-api.md` file was not present in this workspace.

- Base URL: `https://callapi.sunsetgroupbd.com/api/v1/app-activity`
- `POST /ping`, `/calls/sync`, and `/usage/sync`
- JSON requests with the `X-App-Key` header

Provide the same value configured as the backend's `MOBILE_APP_KEY` to Gradle
without committing it:

```powershell
$env:APP_KEY = '<key supplied by Sunset>'
flutter run
```

For an APK:

```powershell
$env:APP_KEY = '<key supplied by Sunset>'
flutter build apk --release
```

Gradle also accepts `-PAPP_KEY=<key>`. The key is inserted into the Android
BuildConfig and can be extracted from a distributed APK; this follows the
provided API contract but is not equivalent to a per-device secret. Use
revocable device credentials for stronger production authentication.

## App behavior

- The employee enters and saves the company SIM number in Device → Settings.
- If Android does not expose the SIM phone number, the employee selects the
  company SIM slot in Settings. The saved active subscription ID is checked
  against each call's phone-account ID; calls from other slots are excluded.
- The Android app creates and persists a random installation UUID.
- The app pings the API at startup and after saving the SIM number.
- At launch, missing Call Log/Phone permissions are requested; Usage Access
  opens its Android settings page. Once permissions are enabled, the app prompts
  the employee to save the company number and select the company SIM slot.
- Call and usage tabs show setup/sync status only. Detailed activity reports are
  admin-only and are not displayed to employees.
- WorkManager schedules a network-constrained sync every hour and an immediate
  unique sync on app launch, company-number save, and company-SIM slot save; the
  Sync screen also supports manual synchronization. Android may defer background
  work due to battery optimization or manufacturer restrictions.
- Call records are kept in a private local SQLite queue. Only a record returned
  as `accepted` or `duplicate` is marked synced; network failures stay pending,
  and server-rejected rows remain visible as rejected.
- Usage sends today and yesterday as Dhaka calendar days, including event-derived
  foreground intervals when Android provides them. On Android 10+, activity
  resume/pause events are used; legacy foreground/background events are used on
  older versions. The app attributes each moment to at most one foreground
  package so overlapping activity events cannot inflate the daily total.
- Per-employee call and app-usage totals are shown in the admin dashboard; the
  employee app does not display those reports.
- Every API request contains the current call-log and Usage Access permission
  states.

## Android permissions and SIM limitations

- Call-log and phone-state permissions must be granted by the employee. The app
  first matches the entered company number against active Android subscription
  information. If Android hides the number, the employee can manually select
  the company SIM slot. In both cases, the call-log phone-account ID must match
  the active subscription; if the selection is stale or a call's SIM account
  is unavailable, that call is not uploaded.
- Android/OEM/carrier combinations differ in whether they expose SIM numbers
  and reliable phone-account IDs. Therefore call collection must be verified
  on the actual company devices before production use.
- Usage Access must be enabled manually in Android Settings. Android background
  restrictions and manufacturer battery management can delay WorkManager jobs.
- Android's UsageStats event history is limited; missed reporting windows may
  mean old intervals cannot be recovered.
- Google Play restricts call-log permissions. Confirm the organization's
  distribution method and applicable Play policy before publishing.
- No messages, recordings, browsing history, screenshots, or private app
  content are collected.

## Development and verification

Run `flutter analyze` and `flutter test` from this project directory.
The Android minimum SDK is API 26 (Android 8.0).
