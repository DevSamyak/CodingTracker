# Codly Home Screen Widget & Push Notification Setup

## Shared Payload Contract (`home_widget`)
`HomeWidgetSync` (`lib/features/home/home_widget_sync.dart`) writes these keys into shared native storage (`AppGroup`: `group.com.example.cpclient.widget`):
- `next_contest_title` (`String`)
- `next_contest_platform` (`String`)
- `next_contest_countdown` (`String`, e.g. `in 2h 15m` or `LIVE NOW`)
- `next_contest_epoch_ms` (`int`)
- `streak_days` (`int`)
- `streak_today_solved` (`int`)
- `streak_daily_goal` (`int`)
- `updated_at` (`String`, UTC ISO-8601)

## Android (Pre-wired)
- Provider: `android/app/src/main/kotlin/com/example/cpclient/KronoHomeWidgetProvider.kt`
- Layout: `android/app/src/main/res/layout/krono_home_widget.xml`
- Metadata: `android/app/src/main/res/xml/krono_home_widget_info.xml`
- Manifest: `.KronoHomeWidgetProvider` registered in `AndroidManifest.xml`.

## iOS WidgetKit Extension Setup
1. Open `client/ios/Runner.xcworkspace` in Xcode.
2. Add **Signing & Capabilities -> App Groups** to the `Runner` target and enable `group.com.example.cpclient.widget`.
3. Add a **Widget Extension** target (`File -> New -> Target -> Widget Extension`) named `KronoHomeWidget` (without Configuration Intent) and add the same App Group `group.com.example.cpclient.widget`.
4. Replace the generated timeline provider/view with a WidgetKit `TimelineProvider` reading from `UserDefaults(suiteName: "group.com.example.cpclient.widget")`:
   ```swift
   let defaults = UserDefaults(suiteName: "group.com.example.cpclient.widget")
   let title = defaults?.string(forKey: "next_contest_title") ?? "All caught up"
   let countdown = defaults?.string(forKey: "next_contest_countdown") ?? "No contests"
   let streak = defaults?.integer(forKey: "streak_days") ?? 0
   ```
5. Keep `widgetKind` equal to `KronoHomeWidget` to match `HomeWidgetSync.iosWidgetKind`.

## Firebase Cloud Messaging (Optional Local / Required for Store Push)
- Android: place your Firebase `google-services.json` in `client/android/app/` and apply the `com.google.gms.google-services` Gradle plugin for production builds.
- iOS: place `GoogleService-Info.plist` in `client/ios/Runner/` and enable **Push Notifications** + **Background Modes -> Remote notifications** in Xcode.
- When Firebase config files are omitted locally, `FcmBridge` cleanly falls back to local notifications without crashing app startup.
