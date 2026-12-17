# Smart REBIT

Teleassistenza Windows basata su RustDesk open source. La base iniziale è RustDesk 1.5.5. L’overlay comune produce Tecnico, Cliente e Quick Support. Le risorse grafiche sono in `branding/` e la configurazione in `config/`.

## Compilazione e pubblicazione

```powershell
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Action Check
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Revision 5
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Action Sign -ReleaseDirectory .\dist\1.5.5.5
pwsh -NoProfile -File .\Build-SmartREBIT.ps1 -Action Publish -ReleaseDirectory .\dist\1.5.5.5 -PublicationApproved
```

Servono Git, Python x64, PowerShell 7.4 o successivo e MSVC 2022 con Windows SDK e CMake. Le altre dipendenze si installano in `.work`. Se una nuova stabile modifica il codice nei punti interessati, il build si arresta per consentire l’allineamento dell’overlay. I candidati sono in `dist/<versione>`, insieme ai sorgenti e agli hash. Il workflow GitHub Windows è manuale e produce solo candidati. Usarlo entro i minuti gratuiti disponibili.

Il servizio dedicato Caddy espone i manifest mediante HTTPS sull’IP Hetzner e rinnova il certificato tramite ACME. La chiave SSH permanente dell’utente `smartrebit-publish` autorizza il caricamento e il rollback dei canali Windows e Android. Il manifest Ed25519 lega ciascun pacchetto a versione, edizione, architettura, dimensione e SHA‑256. L’applicazione ricontrolla il pacchetto prima di avviare il programma di installazione della propria piattaforma. Conservare una copia protetta delle chiavi in `.secrets/`, fuori dagli archivi e da Git.

Per una release Windows destinata a PC con Smart App Control, compilare una nuova revisione con `-CodeSigningThumbprint` e un certificato di firma emesso da un fornitore riconosciuto da Windows. Lo script firma e verifica gli EXE e le DLL prima di assemblare il pacchetto, convalida i componenti già firmati e firma l'eseguibile finale prima di calcolare gli hash. `-Action Sign` firma il manifest degli aggiornamenti. [Indicazioni di Microsoft per Smart App Control](https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/code-signing-for-smart-app-control)

Per l'APK ARM64, usare lo stesso script con `-Platform Android`. La [guida Android](ANDROID.md) contiene i prerequisiti e la procedura di firma.

## Ripristino e configurazione

`-Action Rollback -ReleaseDirectory <versione> -PublicationApproved` riattiva una release archiviata. Un client già aggiornato può tornare esplicitamente alla versione precedente con `-RestoreEdition tecnico` o `-RestoreEdition cliente`. Il profilo viene salvato in una sottocartella adiacente ai dati di configurazione. Il canale ufficiale RustDesk è disattivato. La teleassistenza usa il rendezvous, il relay e la chiave pubblica Hetzner e opera senza API Pro.

Le versioni installate usano il servizio nativo Windows. Quick Support usa il suffisso nativo, una directory e una pipe proprie e la password temporanea. Le autorizzazioni UAC iniziali seguono le policy Windows.

Il nome del prodotto e i percorsi del profilo mantengono lo spazio. Il protocollo Windows usa `smartrebit` e lo script passa ciascun percorso del registro e ciascun nome di servizio come un solo argomento. Dalla revisione 1.5.5.3, installazione e aggiornamento collocano il programma come `Smart REBIT.exe` e ne verificano la presenza prima di aggiornare il registro e avviare il servizio.

La revisione 1.5.5.4 usa l'icona Smart REBIT nella barra della finestra e mostra «Powered by Smart REBIT» in Tecnico, Cliente e Quick Support. L'overlay include la risorsa grafica nella build Flutter di ogni edizione.

Dalla 1.5.5.5 il banner Windows e il pulsante **Aggiorna** aprono lo stesso aggiornamento verificato. La finestra Cliente si ridimensiona quando arriva l'avviso e il pannello supporta lo scorrimento. Se una versione precedente mostra l'avviso tagliato, installa la 1.5.5.5 sopra quella esistente per ripristinare il comando.

## Licenza

Il codice deriva da RustDesk, di Purslane Tech Pte. Ltd. e dei contributori upstream. La licenza è GNU AGPL‑3.0. Conservare i relativi avvisi e rendere disponibile l’archivio sorgente di ogni release dal programma e dalla pagina di distribuzione. Gli originali grafici Smart REBIT sono materiale aziendale.
