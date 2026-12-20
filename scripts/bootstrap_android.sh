#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v flutter >/dev/null || { echo 'Flutter SDK required' >&2; exit 1; }
if [ ! -f android/app/src/main/AndroidManifest.xml ]; then
  scaffold="$(mktemp -d)"
  trap 'rm -rf "$scaffold"' EXIT
  flutter create --platforms=android --org com.dudozi --project-name teumview --no-pub "$scaffold/teumview"
  cp -R "$scaffold/teumview/android" ./android
fi
python3 - <<'PY'
from pathlib import Path
p=Path('android/app/src/main/AndroidManifest.xml')
s=p.read_text()
if 'android.permission.INTERNET' not in s:
    s=s.replace('<application', '<uses-permission android:name="android.permission.INTERNET" />\n    <application', 1)
if 'android.permission.BLUETOOTH_CONNECT' not in s:
    s = s.replace('<application', '<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />\n    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />\n    <uses-feature android:name="android.hardware.bluetooth" android:required="false" />\n    <application', 1)
if 'android.permission.READ_CALENDAR' not in s:
    s=s.replace('<application','<uses-permission android:name="android.permission.READ_CALENDAR" />\n    <application',1)
s=s.replace('android:label="teumview"', 'android:label="틈뷰"')
# Personal data (memo, contacts, calendar cache) must not ride
# Android auto backup; the privacy policy promises on-device only.
if 'android:allowBackup' not in s:
    s=s.replace('<application', '<application android:allowBackup="false"', 1)
if '.PanelDreamService' not in s:
    service = """        <service
            android:name=".PanelDreamService"
            android:label="틈뷰"
            android:exported="true"
            android:permission="android.permission.BIND_DREAM_SERVICE">
            <intent-filter>
                <action android:name="android.service.dreams.DreamService" />
                <category android:name="android.intent.category.DEFAULT" />
            </intent-filter>
        </service>
    """
    s=s.replace('</application>',service+'</application>',1)
if '.DashboardMediaAccess' not in s:
    service = """        <service android:name=".DashboardMediaAccess"
            android:label="틈뷰 음악 및 알림" android:exported="false"
            android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE">
            <intent-filter><action android:name="android.service.notification.NotificationListenerService" /></intent-filter>
        </service>
    """
    s=s.replace('</application>',service+'</application>',1)
s=s.replace('android:label="틈뷰 음악"','android:label="틈뷰 음악 및 알림"').replace('            <meta-data android:name="android.service.notification.default_filter_types" android:value="" />\n','')
if 'android.permission.CALL_PHONE' not in s:
    s=s.replace('<application', '<uses-permission android:name="android.permission.CALL_PHONE" />\n    <uses-feature android:name="android.hardware.telephony" android:required="false" />\n    <application', 1)
if 'android.permission.ACTIVITY_RECOGNITION' not in s:
    s=s.replace('<application', '<uses-permission android:name="android.permission.ACTIVITY_RECOGNITION" />\n    <uses-feature android:name="android.hardware.sensor.stepcounter" android:required="false" />\n    <application', 1)
launcher_query='<intent><action android:name="android.intent.action.MAIN" /><category android:name="android.intent.category.LAUNCHER" /></intent>'
if launcher_query not in s:
    if '<queries>' in s:
        s=s.replace('<queries>', '<queries>'+launcher_query,1)
    else:
        s=s.replace('<application', '<queries>'+launcher_query+'</queries>\n    <application',1)
p.write_text(s)

# Release signing: only when android/key.properties exists (gitignored,
# restored from CI secrets or kept locally). Without it the release
# build keeps the debug signature and cannot be uploaded to Play.
g = Path('android/app/build.gradle.kts')
if g.exists():
    s = g.read_text()
    if 'teumview-release-signing' not in s:
        header = '''// teumview-release-signing
import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

'''
        s = header + s
        s = s.replace(
            '    buildTypes {',
            '''    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {''', 1)
        s = s.replace(
            'signingConfig = signingConfigs.getByName("debug")',
            'signingConfig = if (keystorePropertiesFile.exists()) '
            'signingConfigs.getByName("release") '
            'else signingConfigs.getByName("debug")', 1)
        g.write_text(s)
PY
# Icon PNGs are generated from scripts/generate_icons.py (design source:
# branding/icon.svg) so the design versions as text; regenerate before
# copying so a fresh checkout never ships stale checked-in PNGs.
python3 scripts/generate_icons.py
if [ -d branding/android-res ]; then
  cp -R branding/android-res/. android/app/src/main/res/
fi
kt_dir=android/app/src/main/kotlin/com/dudozi/teumview
mkdir -p "$kt_dir"
cp platform/android/*.kt "$kt_dir/"
flutter pub get
