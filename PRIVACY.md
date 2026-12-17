# Informativa privacy

Smart REBIT Cliente è un’app di teleassistenza. All’avvio comunica con il servizio di rendezvous Smart REBIT per registrare l’ID dispositivo e renderlo raggiungibile. Il servizio riceve i dati di connessione necessari alla registrazione. Quando la connessione diretta non è disponibile, il servizio relay Smart REBIT inoltra il traffico della sessione.

Durante una sessione autorizzata, il tecnico può vedere lo schermo e usare le funzioni abilitate dalle autorizzazioni della sessione, ad esempio tastiera, mouse e trasferimento file. La persona che amministra il dispositivo può cambiare le autorizzazioni e le credenziali di accesso dall’app.

L’app contatta il canale Smart REBIT via HTTPS per controllare e scaricare gli aggiornamenti. I servizi di rendezvous, relay e aggiornamento si trovano sul server Smart REBIT ospitato presso Hetzner. [Informativa privacy di Hetzner](https://www.hetzner.com/legal/privacy-policy/).

Il [repository GitHub](https://github.com/rikishi1996/SmartREBIT) ospita codice, build e segnalazioni pubbliche. Evita di includere ID dispositivo, credenziali o dati delle sessioni nelle segnalazioni. [Informativa privacy di GitHub](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

La [Code signing policy](CODE_SIGNING.md) descrive il servizio per firmare le build. Al servizio di firma vengono inviati l’installer generato da GitHub Actions e i dati di provenienza della build. [Informativa privacy di SignPath](https://signpath.io/privacy-policy).
