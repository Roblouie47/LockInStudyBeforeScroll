Release keystore setup

1. Generate keystore:
   keytool -genkeypair -v -keystore release-keystore.jks -alias lockin_release -keyalg RSA -keysize 2048 -validity 10000

2. Store the generated .jks in this folder.

3. Copy ../key.properties.template to ../key.properties and fill real credentials.

4. In CI, use environment variables instead of key.properties:
   ANDROID_KEYSTORE_PATH
   ANDROID_KEYSTORE_PASSWORD
   ANDROID_KEY_ALIAS
   ANDROID_KEY_PASSWORD

Security notes
- Do not commit .jks files.
- Do not commit android/key.properties.
- Rotate passwords if leaked.
