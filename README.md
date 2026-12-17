# Smart REBIT

Smart REBIT è un fork di RustDesk per la teleassistenza autorizzata. L’edizione Cliente per Windows riceve le sessioni di assistenza e può installare il servizio Windows dopo l’autorizzazione amministrativa. Il cliente può terminare la sessione dall’app. Per disinstallare, aprire **Impostazioni → App → App installate**, selezionare **Smart REBIT** e scegliere **Disinstalla**.

Smart REBIT Cliente is an incoming-only Windows remote support app based on RustDesk. Users or their administrators authorize access with the app’s permissions and credentials.

## Download per Windows

- [Smart REBIT Cliente 1.5.5.5 x64](https://91.99.8.1/releases/1.5.5.5/SmartREBIT-Cliente-Setup.exe)
- [Sorgenti corrispondenti della release 1.5.5.5](https://91.99.8.1/releases/1.5.5.5/SmartREBIT-Sorgenti.zip)
- [Code signing policy](CODE_SIGNING.md) · [Informativa privacy](PRIVACY.md)

Il download attuale precede l’integrazione SignPath.

## Sorgenti e compilazione

Il repository contiene il fork RustDesk e gli script, gli overlay e la grafica Smart REBIT nella cartella [smartrebit](smartrebit/README.md). Il workflow [Compila e firma Smart REBIT Cliente](.github/workflows/sign-cliente.yml) genera il candidato Windows e il relativo archivio dei sorgenti.

Il codice è distribuito con licenza [GNU AGPL-3.0](LICENCE). Consulta gli [avvisi di licenza Smart REBIT](smartrebit/LICENZA.md) e il [README di RustDesk](README-RUSTDESK.md).
