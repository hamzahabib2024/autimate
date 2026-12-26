# Firestore rules tests

Runs `firestore.rules` against the local emulator. Nothing touches the live
project. Needs Node and Java 21+ (Android Studio's bundled `jbr` works).

```powershell
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
npm install
npm test
```
