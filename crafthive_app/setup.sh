#!/usr/bin/env bash
# One-time setup on macOS/Linux: creates the Android and web folders, adds the
# Internet permission (needed to download the Plus Jakarta Sans font), lets password-reset
# links open the app, and installs packages.
set -e
cd "$(dirname "$0")"
flutter create --platforms=android,web --org ph.crafthive --project-name crafthive .
MANIFEST=android/app/src/main/AndroidManifest.xml
if ! grep -q "android.permission.INTERNET" "$MANIFEST"; then
  sed -i.bak 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$MANIFEST" && rm -f "$MANIFEST.bak"
fi
# Push notifications need this permission on Android 13 and newer (Firebase Cloud Messaging)
if ! grep -q "android.permission.POST_NOTIFICATIONS" "$MANIFEST"; then
  sed -i.bak 's#<application#<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n    <application#' "$MANIFEST" && rm -f "$MANIFEST.bak"
fi
# Show the app name as "CraftHive" under the icon
sed -i.bak 's#android:label="crafthive"#android:label="CraftHive"#' "$MANIFEST" && rm -f "$MANIFEST.bak"
# Password-reset links from the email open the app (Supabase Auth)
if ! grep -q "ph.crafthive.app" "$MANIFEST"; then
  python3 - "$MANIFEST" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
link = '''            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="ph.crafthive.app" android:host="reset-password"/>
            </intent-filter>
            <meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>
'''
open(p, 'w').write(s.replace('        </activity>', link + '        </activity>', 1))
PY
fi
# Shared item and store links (ph.crafthive.app://open/...) open the app too
if ! grep -q 'android:host="open"' "$MANIFEST"; then
  python3 - "$MANIFEST" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
link = '''            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="ph.crafthive.app" android:host="open"/>
            </intent-filter>
'''
open(p, 'w').write(s.replace('        </activity>', link + '        </activity>', 1))
PY
fi
# "Take a photo" opens the phone's camera app (image_picker). Android 11 and newer
# only let CraftHive see that app when it is listed under <queries>.
if ! grep -q "android.media.action.IMAGE_CAPTURE" "$MANIFEST"; then
  python3 - "$MANIFEST" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
if '</queries>' not in s:
    s = s.replace('</manifest>', '    <queries>\n    </queries>\n</manifest>', 1)
camera = '''        <intent>
            <action android:name="android.media.action.IMAGE_CAPTURE"/>
        </intent>
    </queries>'''
open(p, 'w').write(s.replace('    </queries>', camera, 1))
PY
fi
flutter pub get
echo "Done. Run: flutter run   (or: flutter build apk --release)"
