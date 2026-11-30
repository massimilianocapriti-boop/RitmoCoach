# RitmoCoach

App iPhone + Apple Watch che legge il battito cardiaco mentre corri o cammini e ti dice se **aumentare**, **diminuire** o **mantenere** il ritmo.

- **Apple Watch** – avvia l'allenamento, legge battito, distanza, passo ed energia in tempo reale e ti guida con vibrazioni e voce. Funziona anche senza iPhone dietro.
- **iPhone** – avvio dell'allenamento sul Watch, creazione di allenamenti personalizzati, profilo cardiaco (età, FC a riposo, FC massima, limite di sicurezza), zone, preferenze del coach e storico degli allenamenti da Salute.

### Allenamenti personalizzati

Nella scheda **Allenamento** dell'iPhone, **Crea un allenamento** parte da un modello (ripetute a tempo, ripetute sui 1000 m, progressivo, corsa e cammino a tempo, camminata a intervalli, libero) che poi si modifica liberamente:

- un allenamento è fatto di **blocchi**, e ogni blocco si può **ripetere** (es. 6 × (3 min veloce + 2 min piano));
- ogni **fase** ha un tipo (riscaldamento, lavoro, recupero, defaticamento), corsa o cammino, una durata **a tempo o a distanza** e un obiettivo cardiaco: una **zona** del profilo, **battiti** scelti a mano, oppure **Tempo**, cioè nessuna fascia (es. corsa 3 minuti e cammino 1 minuto): il coach interviene solo vicino al limite di sicurezza, dice di rallentare sopra il limite − 5 bpm e non dice mai "accelera" né "sei in zona";
- l'obiettivo resta sempre almeno 5 bpm sotto il limite di sicurezza, come negli allenamenti pronti.

Gli allenamenti arrivano al Watch con le impostazioni e si avviano dall'iPhone o dal Watch. Durante l'allenamento il Watch annuncia ogni fase a voce ("Ripetuta 2 di 6: corri 3 minuti, zona 4."), mostra quanto manca alla fine della fase e, scorrendo a destra, l'elenco delle fasi. Il coach chiede di accelerare solo nelle fasi di lavoro e, dopo ogni cambio di fase, aspetta 45 s prima di dire "accelera" o "rallenta", perché il cuore ha bisogno di tempo per adattarsi. Il tempo delle fasi si ferma in pausa.

**Altre ripetute.** All'ultimo giro di un blocco ripetuto (di solito all'inizio dell'ultimo recupero) il Watch chiede a voce "Ripetute finite: ne vuoi fare un'altra?" e mostra **Sì** e **No**. Con Sì aggiunge una ripetuta (lavoro e recupero) dopo la fase in corso e alla fine richiede; con No, o senza risposta entro la fine della fase, si prosegue con il piano. Il doppio tap con le dita (Watch Series 9 e successivi, Ultra 2) vale come Sì. Si risponde sul Watch perché Apple non permette alle app del Watch di riconoscere la voce.

### Avvio dall'iPhone

Nella scheda **Allenamento** dell'iPhone si sceglie l'allenamento e lo si avvia sul Watch:

1. l'iPhone manda al Watch l'allenamento scelto con WatchConnectivity (contesto + messaggio immediato);
2. poi apre l'app sul Watch con `HKHealthStore.startWatchApp(with:)`, che trasmette solo "corsa" o "camminata";
3. il Watch parte subito: se la scelta precisa non è ancora arrivata usa un allenamento provvisorio della stessa attività (corsa lenta o camminata veloce) e lo sostituisce appena arriva, entro un minuto, senza fermare la sessione.

### Tapis roulant (Kingsmith X21)

Con l'interruttore **Sul tapis roulant** (scheda Allenamento sull'iPhone, oppure in cima all'elenco sul Watch) l'allenamento diventa al chiuso e il **Watch si collega via Bluetooth** al tapis roulant Kingsmith (es. X21, nome Bluetooth `KS-NACH-X21C`), senza iPhone in mezzo:

- legge **velocità e distanza** del nastro, più precise di quelle stimate dal polso; le fasi a distanza usano la distanza del nastro;
- con **Velocità automatica** (Profilo → Tapis roulant) **regola la velocità in base al battito** al posto delle indicazioni "accelera/rallenta":
  - per il battito cambi sempre di 0,5 km/h, in su o in giù, al massimo ogni 45 s;
  - al cambio di fase (es. camminata → corsa) la velocità nuova arriva subito, con un solo comando;
  - mai oltre la velocità massima scelta;
  - accelera solo quando il coach lo permetterebbe: dopo il riscaldamento, nelle fasi di lavoro, mai nei 45 s dopo un cambio di fase;
  - se il battito supera il limite di sicurezza scende subito alla velocità "battito troppo alto";
  - negli allenamenti personalizzati puoi scegliere per ogni fase la **velocità minima e massima** (es. corsa 6,5–8 km/h, camminata 4–5): la fase parte dalla massima e, se il battito supera l'obiettivo, il Watch scende fino alla minima e, quando il battito torna giù, risale fino alla massima. Con l'obiettivo **Tempo** conta solo il battito vicino al limite di sicurezza. Con minima e massima uguali la velocità resta fissa. Se il nastro è fermo, la velocità della fase si manda appena parte;
  - nelle fasi senza velocità scelta torna alla velocità usata l'ultima volta in una fase uguale, anche se l'avevi scelta con i tasti (la prima volta la stima dalla differenza tra gli obiettivi; con l'obiettivo Tempo non stima nulla);
  - se cambi velocità con i tasti o il telecomando si ferma per 1 minuto;
  - **non avvia e non ferma mai il nastro**, e agisce solo in modalità manuale.

Il tapis roulant accetta una sola app alla volta: **chiudi KS Fit** prima di iniziare. Il protocollo (messaggi di testo in base64 con una tabella di sostituzione, diversa a seconda del firmware) è descritto dal progetto open source [QZ](https://github.com/cagnulein/qdomyos-zwift); RitmoCoach lo implementa da zero e riconosce da solo la tabella giusta.

Con un KS-NACH-X21C vero sono provati il collegamento, la lettura di velocità, stato e distanza (tabella 5) e la velocità automatica. Se qualcosa non va: **Profilo → Tapis roulant → Diagnostica** sull'iPhone mostra cosa si sono detti Watch e tapis roulant nell'ultimo allenamento, e si può condividere come testo.

## Struttura

```
RitmoCoach/
├── RitmoCore/          pacchetto Swift condiviso: zone cardiache, logica del coach, impostazioni (+ test)
├── Watch/              app watchOS: sessione HealthKit, coach in tempo reale, schermate
├── iOS/                app iPhone: profilo, zone, storico, sincronizzazione col Watch
├── project.yml         descrizione del progetto Xcode (generato con XcodeGen)
├── .github/workflows/  test, compilazione e invio a TestFlight su GitHub
└── scripts/            preparazione di certificato e segreti per la firma
```

Requisiti dei dispositivi: iPhone con iOS 17+ e Apple Watch con watchOS 10+.

## Compilare senza Mac

Il progetto Xcode non è nel repository: viene generato da [project.yml](project.yml) con [XcodeGen](https://github.com/yonaskolb/XcodeGen). La compilazione avviene su GitHub, nella scheda **Actions**:

| Automazione | Quando parte | Cosa fa | Serve l'account Apple? |
|---|---|---|---|
| Test logica coach | a ogni push | test di `RitmoCore` su Linux | no |
| Compila | a ogni push su `main` | compila app iPhone + Watch su un Mac di GitHub, senza firma | no |
| TestFlight | a mano (*Run workflow*) | firma l'app e la carica su TestFlight | sì |

Per installare l'app su iPhone e Watch segui [GUIDA-TESTFLIGHT.md](GUIDA-TESTFLIGHT.md).

Con un Mac: `brew install xcodegen && xcodegen generate`, poi apri `RitmoCoach.xcodeproj`. Il simulatore del Watch genera un battito finto durante gli allenamenti: va bene per provare le schermate, ma il coach va provato su strada col Watch vero.

## Test della logica del coach

La logica è in `RitmoCore` e non dipende da HealthKit, quindi si testa senza dispositivi:

```bash
cd RitmoCore
swift test
```

I test simulano flussi di battito (in zona, sopra zona, riscaldamento, sovracorrezione, battito pericoloso, corsa/cammino, cambi di fase degli allenamenti personalizzati) e verificano quali indicazioni escono e quando. Controllano anche l'avanzamento delle fasi a tempo e a distanza, la domanda sulle ripetute in più, i testi letti a voce e la lettura delle impostazioni salvate dalle versioni precedenti.

## Come decide il coach

Le zone si calcolano con il metodo **Karvonen** (riserva cardiaca = FC max − FC a riposo). La FC max, se non misurata, è stimata con la formula di Tanaka (208 − 0,7 × età).

| Allenamento | Obiettivo (% riserva cardiaca) | Attività |
|---|---|---|
| Camminata | 45–60% | cammino |
| Camminata veloce | 55–68% | cammino |
| Corsa e cammino | corri fino al 75%, cammina fino al 60% | alterna |
| Corsa lenta | 60–70% (zona 2) | corsa |
| Corsa media | 70–80% (zona 3) | corsa |
| Corsa a soglia | 80–88% (zona 4) | corsa |

Regole principali (in `CoachEngine.swift`):

- **Sicurezza prima di tutto**: sopra il limite (95% della FC max, oppure quello impostato dal medico) il Watch dice *"fermati e cammina"* e lo ripete ogni 20 s.
- **Media del battito** sugli ultimi secondi, per ignorare gli sbalzi del sensore.
- **Tolleranza di ±3 bpm** fuori dall'obiettivo prima di intervenire.
- **Riscaldamento** (5 min, regolabile): non ti chiede di accelerare all'inizio.
- **Ritardo del cuore**: dopo un'indicazione aspetta 45 s prima di dare quella opposta, e ripete la stessa solo dopo 90 s.
- **Tendenza**: se il battito sta già tornando verso la zona (±4 bpm/min), non dice niente.
- **"Sei in zona"** viene detto una volta sola, dopo 10 s stabili dentro l'obiettivo.

Vibrazioni: ⬆️ accelera, ⬇️ rallenta, ✅ in zona, 🔔 cambio corsa/cammino, ❗ doppia vibrazione forte per fermarsi.

## Cosa si può leggere dal Watch in tempo reale

Durante un allenamento Apple Watch fornisce alle app **battito**, **distanza**, **velocità di corsa** ed **energia attiva**. Saturazione dell'ossigeno, variabilità cardiaca ed ECG vengono misurati solo in momenti specifici e non sono disponibili in tempo reale, quindi il coach si basa sul battito.

## Prossimi passi possibili

- Vista live sull'iPhone durante l'allenamento (mirroring della sessione, iOS 17+).
- Complicazione / Smart Stack per avviare l'allenamento dal quadrante.
- Obiettivo di passo oltre che di battito nelle fasi degli allenamenti personalizzati.
- Avviso pochi secondi prima della fine di una fase ("tra 10 secondi: recupero").
- Tapis roulant: distanza del nastro salvata in Salute al posto di quella stimata dal polso; pendenza; altri modelli (protocollo standard FTMS).
- Grafico del battito nello storico con le zone colorate.

---

RitmoCoach non è un dispositivo medico. Se hai patologie cardiache o dubbi, parla con il medico prima di allenarti e imposta nel profilo il limite che ti indica.
