# Gulf Physiology Jobs — Android app + 2:00 PM report service

Native Android app (Kotlin, Jetpack Compose, Material 3) plus a FastAPI worker that searches Gulf
university portals and job boards for **Physiology** faculty posts, keeps only **Assistant, Associate
and Full Professor** roles worth **≥ 5,000 JOD per month** (base + standard allowances), and delivers
the result every day at **2:00 PM (UTC+3)** as an Android notification, an in-app message and a
bilingual (English + Arabic) email to the configured recipients (kept in the `EMAIL_RECIPIENTS` secret, not in the code).

```
GulfPhysioJobs/
├── app/                         Android app (minSdk 26, targetSdk 35)
│   ├── build.gradle.kts         R8 + release signing → installable APK
│   └── src/main/
│       ├── AndroidManifest.xml  INTERNET, POST_NOTIFICATIONS, SCHEDULE_EXACT_ALARM, RECEIVE_BOOT_COMPLETED, WAKE_LOCK…
│       ├── res/values/strings.xml       English
│       ├── res/values-ar/strings.xml    Arabic (RTL)
│       └── java/com/gulfphysio/jobs/
│           ├── domain/salary/JodSalaryConverter.kt   5,000 JOD engine
│           ├── domain/filter/AcademicRankClassifier.kt
│           ├── data/local/  Room entities, DAOs (message center + search)
│           ├── data/remote/ Retrofit + kotlinx.serialization
│           ├── scheduler/   DailyReportScheduler (AlarmManager + WorkManager), AlarmReceiver, BootReceiver, worker
│           ├── fcm/         PhysioMessagingService
│           └── ui/          DashboardScreen, JobDetailScreen, DailyMessagesScreen, DailyReportScreen, EmailReportSettingsScreen
├── backend/                     FastAPI scraper + JOD conversion + email + FCM
├── .github/workflows/           APK build in the cloud; free daily 2 PM report (daily-report.yml)
└── build-apk.sh                 one-command local build
```

## 0. Free mode: GitHub runs everything (no server)

`.github/workflows/daily-report.yml` runs the search every day at 13:20 (UTC+3), publishes the results as
static JSON under `public/api/...`, waits until 14:00 and emails the report. The app reads those files from
`https://raw.githubusercontent.com/<owner>/<repo>/main/public/` (the `Build Android APK` workflow bakes that
URL in automatically). Setup:

1. Make the repository **public** (the app reads the files without a password).
2. Add repository secrets: `EMAIL_RECIPIENTS` (comma-separated), `SMTP_USER` (Gmail address) and
   `SMTP_PASSWORD` (a Gmail app password). Optional: `SMTP_HOST`, `SMTP_PORT`, `EMAIL_FROM`, `RESEND_API_KEY`.
3. Actions → *Daily 2 PM report* → *Run workflow* to test right away.

In this mode the in-app "Trigger now" button refreshes from the latest published report; to search and
email immediately, use *Run workflow* on GitHub. Recipients are changed in the `EMAIL_RECIPIENTS` secret.
GitHub can start scheduled runs late on busy days, which is why the search starts 40 minutes early.

## 1. Build the APK

Requirements: JDK 17+, Android SDK (Android Studio installs it). Then:

```bash
cd GulfPhysioJobs
echo "sdk.dir=$HOME/Android/Sdk" > local.properties          # macOS: $HOME/Library/Android/sdk
./gradlew assembleDebug                                       # → app/build/outputs/apk/debug/GulfPhysioJobs-1.0.0-debug.apk
./gradlew assembleRelease \
  -PBACKEND_BASE_URL=https://your-backend.example.com/ \
  -PBACKEND_API_KEY=your-api-key                              # → app/build/outputs/apk/release/GulfPhysioJobs-1.0.0-release.apk
# or simply:
./build-apk.sh https://your-backend.example.com/ your-api-key
```

Install on a phone (USB debugging on): `adb install -r app/build/outputs/apk/release/GulfPhysioJobs-1.0.0-release.apk`,
or copy the APK to the phone and open it (allow "Install unknown apps").

**Release signing.** Without a key, `assembleRelease` signs with the debug key so the APK still installs.
For your own key:

```bash
keytool -genkeypair -v -keystore release.jks -alias gulfphysio -keyalg RSA -keysize 4096 -validity 10000
cp keystore.properties.example keystore.properties   # fill in the passwords
./gradlew assembleRelease
```

**No Android SDK? Build in the cloud.** Push this folder to a GitHub repository; the
`Build Android APK` workflow runs on every push (or "Run workflow") and attaches both APKs as the
`GulfPhysioJobs-apk` artifact. Set the repository variable `BACKEND_BASE_URL` and secret `BACKEND_API_KEY`
first; optional secrets `GP_KEYSTORE_BASE64`, `GP_KEYSTORE_PASSWORD`, `GP_KEY_ALIAS`, `GP_KEY_PASSWORD`,
`GOOGLE_SERVICES_JSON_BASE64`.

The server URL and API key can also be changed later inside the app (Settings → Report server).

## 2. Run the backend

```bash
cd backend
cp .env.example .env              # set API_KEY, email (Resend or SMTP), optional Firebase
docker compose up -d --build      # or: pip install -r requirements.txt && uvicorn app.main:app --port 8000
curl -H "X-Api-Key: $API_KEY" -X POST localhost:8000/api/reports/trigger -H 'content-type: application/json' -d '{"send_email":true}'
```

Host it on any always-on box (a small VPS, Railway, Fly.io, Render…) behind HTTPS. The built-in
scheduler crawls at **13:15** and emails/pushes at **14:00** `Asia/Amman` (UTC+3 all year). If your
host sleeps when idle, set `RUN_IN_PROCESS_SCHEDULER=false` and call `POST /api/cron/prepare` and
`POST /api/cron/dispatch` from an external cron (`.github/workflows/backend-cron.yml` does this).

CLI equivalents: `python -m app.cli prepare | dispatch | trigger | preview out.html`. Tests: `pytest -q`.

| Endpoint | Purpose |
|---|---|
| `GET /api/reports/latest` | The 2:00 PM report the app downloads |
| `POST /api/reports/trigger` | "Trigger 2:00 PM Report & Email Now" |
| `GET/PUT /api/settings/email` | Recipients and on/off switch (synced from the app) |
| `POST /api/devices` | FCM token registration |
| `GET /api/fx` | Today's KWD/QAR/AED/SAR/OMR → JOD rates |
| `GET /api/reports/latest/email-preview` | See the HTML email in a browser |

Email: set `RESEND_API_KEY` (simplest; verify your sending domain) **or** SMTP (`SMTP_HOST`, `SMTP_USER`,
`SMTP_PASSWORD`; for Gmail use an App Password). University mail servers may filter new senders, so
send one test and mark it "not spam".

## 3. How 2:00 PM delivery is guaranteed

1. **Server**: crawls at 13:15, then at 14:00 sends the email to both professors and a high-priority FCM data message.
2. **Phone**: `AlarmManager.setExactAndAllowWhileIdle` fires at 14:00:00 even in Doze; the receiver fetches the
   prepared report within its Doze allowance and posts the notification, or hands over to an expedited
   WorkManager job that retries when the network returns.
3. **Safety net**: a daily WorkManager job at 14:10 catches a missed alarm; `BOOT_COMPLETED`, app update,
   time-zone and exact-alarm-permission changes re-arm everything.
4. All three paths collapse into one notification per day (same ID, alert once).

On Android 12+ the app asks for the "Alarms & reminders" permission; on Android 13+ it asks for
notification permission on first launch, with a banner if declined. Some phones (Xiaomi, Huawei,
Oppo, Samsung "deep sleep") also need *Battery → Unrestricted* for the app.

## 4. Search and filtering rules

- **Keywords**: Physiology, Medical/Human/Clinical Physiology, علم وظائف الأعضاء, الفسيولوجيا (`backend/app/sources.yaml`).
- **Sources**: HigherEdJobs, Times Higher Education, Chronicle, Bayt, GulfTalent, and the HR portals of Kuwait
  University, Qatar University, UAEU, Khalifa University, MBRU, King Saud University, KAU, KAUST and Sultan Qaboos
  University. Portal URLs change; edit `sources.yaml` when a source stops returning results (failed sources are
  listed in each report). You can also add positions by hand in `backend/data/manual_listings.yaml`.
- **Ranks**: only Assistant / Associate / Full Professor (English and Arabic titles). Postdoc, lecturer,
  technician, teaching/research assistant and معيد are excluded unless an eligible rank is named.
- **Salary**: base + housing + transport + academic/other allowances are parsed from the advert (monthly or
  annual, ranges use the midpoint) and converted with the day's FX. Anything under 5,000 JOD is dropped, on the
  server and again on the phone.
- **No salary in the advert**: with `UNKNOWN_SALARY_POLICY=estimate` (default) the advert is still shown,
  marked *salary not stated* / *الراتب غير مذكور*, with a rough figure from `backend/app/salary_scales.yaml`;
  the 5,000 JOD minimum is applied only to stated salaries. Set it to `exclude` to drop such adverts.
  ⚠️ The figures in that file are placeholders, not verified scales. Please replace them.

## 5. Optional: Firebase push

Create a Firebase project, add an Android app with package `com.gulfphysio.jobs`, put `google-services.json`
in `app/`, and give the backend a service-account key via `FIREBASE_CREDENTIALS`. Without Firebase the app
still alerts at 2:00 PM through its own exact alarm.
