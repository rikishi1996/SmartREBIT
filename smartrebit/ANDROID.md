# Smart REBIT per Android

L'APK Android usa l'identificativo `it.smartrebit.app` e la configurazione Smart REBIT per server ID, relay e chiave pubblica. L'app permette di avviare assistenza verso un altro dispositivo e di ricevere assistenza sul telefono. La condivisione dello schermo e il controllo dell'input usano le autorizzazioni native di Android.

## Compilazione

Usare l'Android SDK per Windows con piattaforma 36, NDK 28.2.13676358, Build Tools 36.1.0 e un JDK 17 o 21. Fornire il percorso del JDK con `-JavaHome` o in `JAVA_HOME`. Lo script legge l'SDK da `-AndroidSdk`, `ANDROID_HOME` o dal percorso Android predefinito.

```powershell
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Platform Android -Tag 1.5.5 -Revision 6 -JavaHome 'C:\percorso\jdk-21'
```

Le release ARM64 sono in `dist/android/<versione>/`, con APK, sorgenti e SHA-256. Le librerie native sono allineate a 16 KiB e caricate direttamente dall'APK. Lo script usa uno spazio di compilazione separato per le librerie native Android.

## Firma e aggiornamenti

La prima compilazione crea un keystore Android dedicato in `.secrets/`. Mantieni una copia protetta del keystore e della relativa password recuperabile. Il file della password è protetto da Windows DPAPI per l'utente che ha compilato l'APK. Usa lo stesso identificativo e la stessa chiave di firma per installare le versioni successive sopra quella esistente.

Dalla versione 1.5.5.6 l'app mostra le nuove versioni nella schermata principale. Puoi controllarle anche da **Impostazioni → Info programma → Controlla aggiornamenti**. Installa una volta l'APK 1.5.5.6 sopra la versione precedente per attivare questa funzione. L'app verifica il manifest Ed25519, la versione, l'architettura e lo SHA-256 prima di aprire il programma di installazione Android. Conferma l'installazione quando Android la propone.

Il canale Android usa `https://91.99.8.1/releases/android/manifest.json`. I pacchetti e gli archivi sorgente restano disponibili sotto `releases/android/<versione>/`. Lo script controlla l'identificativo, l'architettura e il certificato dell'APK prima di firmare il manifest o di pubblicare.

```powershell
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Action Sign -Platform Android -ReleaseDirectory .\dist\android\1.5.5.6 -JavaHome 'C:\percorso\jdk-21'
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Action Publish -Platform Android -ReleaseDirectory .\dist\android\1.5.5.6 -JavaHome 'C:\percorso\jdk-21' -PublicationApproved
```

`-Action Rollback -Platform Android` riporta il canale a una release archiviata. Un dispositivo già aggiornato può ricevere una correzione con un codice di versione maggiore, come richiesto dal programma di installazione Android. L'archivio sorgente accompagna ogni APK secondo la [licenza del progetto](LICENZA.md).
