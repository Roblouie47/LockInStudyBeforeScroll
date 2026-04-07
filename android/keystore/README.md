Release keystore setup

1. Generate keystore:
   keytool -genkeypair -v -keystore release-keystore.jks -alias lockin_release -keyalg RSA -keysize 2048 -validity 10000

2. Store the generated .jks in this folder.

3. Copy ../key.properties.template to ../key.properties and fill real credentials.

4. Copy ../release.properties.template to ../release.properties and fill release billing/ad/security values.

5. In CI, use environment variables instead of local property files:
   ANDROID_KEYSTORE_PATH
   ANDROID_KEYSTORE_FILE (alternative)
   ANDROID_KEYSTORE_PASSWORD
   ANDROID_KEY_ALIAS
   ANDROID_KEY_PASSWORD

   ADMOB_ANDROID_APP_ID
   ADMOB_ANDROID_BANNER_AD_UNIT_ID
   ADMOB_ANDROID_REWARDED_AD_UNIT_ID
   ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID
   REMOVE_ADS_PRODUCT_ID
   BILLING_BACKEND_BASE_URL
   BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64
   BILLING_BACKEND_TLS_PINS
   PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER
   EXPECTED_RELEASE_SIGNING_CERT_SHA256

6. Build release artifacts with required hardening flags:
   flutter build appbundle --release --obfuscate --split-debug-info=build/symbols/aab
   flutter build apk --release --obfuscate --split-debug-info=build/symbols/apk

Security notes
- Do not commit .jks files.
- Do not commit android/key.properties.
- Do not commit android/release.properties.
- Rotate passwords if leaked.
