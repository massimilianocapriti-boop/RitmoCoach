# Da Windows a TestFlight: guida passo passo

Obiettivo: installare RitmoCoach su iPhone e Apple Watch senza un Mac.
GitHub compila l'app su un suo Mac, la firma e la carica su TestFlight. Tu la installi dall'app TestFlight.

I passaggi 1–2 sono gratuiti e servono a verificare che il codice compili. Dal 3 in poi serve l'Apple Developer Program (99 €/anno).

---

## 1. GitHub

1. Crea un account su [github.com](https://github.com) (se non ce l'hai).
2. **+ → New repository**, nome `RitmoCoach`, **senza** README, .gitignore o licenza.
   - **Pubblico**: minuti di compilazione su Mac illimitati, ma il codice è visibile a tutti (non contiene dati personali né chiavi).
   - **Privato**: codice visibile solo a te, ma il piano gratuito offre pochi minuti Mac al mese (circa una quindicina di build).
3. Copia l'indirizzo del repository (es. `https://github.com/tuonome/RitmoCoach.git`) e mandalo a Claude, che carica il codice.

## 2. Primo controllo (gratis)

Nella scheda **Actions** del repository partono da sole due automazioni:

- **Test logica coach** – verifica le decisioni del coach (1–2 minuti).
- **Compila** – compila app iPhone + Watch su un Mac di GitHub (10–15 minuti).

Se una diventa rossa, apri il dettaglio e copia l'errore a Claude.

## 3. Apple Developer Program

1. Iscriviti da [developer.apple.com/programs/enroll](https://developer.apple.com/programs/enroll) o dall'app **Apple Developer** su iPhone (è più semplice). Scegli "Individuo".
2. L'approvazione può richiedere fino a 48 ore.

## 4. Identificativi, certificato e profili

Su [developer.apple.com/account/resources](https://developer.apple.com/account/resources):

Scegli il tuo identificativo dell'app, in formato dominio al contrario, per esempio `it.mariorossi.ritmocoach`. Deve essere unico al mondo e non si può cambiare dopo.

**Identifiers → +**
1. *App IDs* → *App* → Description `RitmoCoach`, Bundle ID *Explicit* `it.mariorossi.ritmocoach` → nella lista Capabilities spunta **HealthKit** → Register.
2. Di nuovo, Description `RitmoCoach Watch`, Bundle ID `it.mariorossi.ritmocoach.watchkitapp` (stesso identificativo + `.watchkitapp`) → **HealthKit** → Register.

**Certificates → +**
3. Scegli **Apple Distribution** → carica il file `richiesta-certificato.csr` che trovi nella cartella `RitmoCoach-firma` dentro la tua cartella utente di Windows → scarica il certificato (`distribution.cer`) e salvalo nella stessa cartella.

**Profiles → +**
4. *Distribution* → **App Store Connect** → App ID `it.mariorossi.ritmocoach` → il certificato appena creato → nome `RitmoCoach AppStore` → Generate → Download nella stessa cartella.
5. Ripeti per `it.mariorossi.ritmocoach.watchkitapp`, nome `RitmoCoach Watch AppStore`.

## 5. App Store Connect

Su [appstoreconnect.apple.com](https://appstoreconnect.apple.com):

1. **App → + → Nuova app**: piattaforma iOS, nome `RitmoCoach` (se è già preso, aggiungi qualcosa: deve essere unico sull'App Store), lingua italiano, il bundle ID creato sopra, SKU `ritmocoach`.
2. **Utenti e accesso → Integrazioni → API di App Store Connect** (la prima volta chiede di richiedere l'accesso, è immediato) → **Chiavi team → +** → nome `GitHub`, accesso **App Manager** → Genera.
   - Scarica il file `AuthKey_XXXXXXXXXX.p8` nella cartella `RitmoCoach-firma`. **Si scarica una volta sola.**
   - Annota l'**Issuer ID** mostrato in alto nella pagina.

## 6. Segreti su GitHub

Quando la cartella `RitmoCoach-firma` contiene `.cer`, i due `.mobileprovision` e il `.p8`, chiedi a Claude di eseguire:

```bash
bash scripts/prepara-segreti.sh
```

Lo script crea in `RitmoCoach-firma/segreti/` un file di testo per ogni segreto. Nel repository GitHub: **Settings → Secrets and variables → Actions → New repository secret**, e per ogni file crea un segreto con lo **stesso nome** del file (senza `.txt`) incollando il contenuto:

| Segreto | Da dove viene |
|---|---|
| `APPLE_TEAM_ID` | `APPLE_TEAM_ID.txt` |
| `APP_BUNDLE_ID` | `APP_BUNDLE_ID.txt` |
| `DIST_CERT_P12_BASE64` | `DIST_CERT_P12_BASE64.txt` |
| `DIST_CERT_P12_PASSWORD` | `DIST_CERT_P12_PASSWORD.txt` |
| `PROFILE_IOS_BASE64` | `PROFILE_IOS_BASE64.txt` |
| `PROFILE_WATCH_BASE64` | `PROFILE_WATCH_BASE64.txt` |
| `ASC_KEY_ID` | `ASC_KEY_ID.txt` |
| `ASC_KEY_P8` | `ASC_KEY_P8.txt` |
| `ASC_ISSUER_ID` | l'Issuer ID annotato al passo 5 |

Poi cancella la cartella `segreti` (i valori ormai sono su GitHub). Tieni invece `chiave-privata.key` e gli altri file: servono per rinnovare certificato e profili.

## 7. Prima build su TestFlight

1. GitHub → **Actions → TestFlight → Run workflow**. Dura circa 15–20 minuti.
2. App Store Connect elabora la build per altri 10–30 minuti (ti arriva una mail).
3. App Store Connect → la tua app → **TestFlight → Test interni → +**: crea un gruppo e aggiungi te stesso come tester.
4. Su iPhone installa l'app **TestFlight** dall'App Store, entra con lo stesso Apple ID e installa RitmoCoach.
5. L'app Watch si installa da sola. Se non succede: app **Watch** su iPhone → scorri fino a RitmoCoach → **Installa**.

## Aggiornare l'app

Ogni modifica al codice: Claude la carica su GitHub, "Compila" verifica che compili, poi tu avvii **TestFlight → Run workflow**. La nuova versione arriva nell'app TestFlight.

Le build di TestFlight scadono dopo 90 giorni. Certificato e profili durano un anno: alla scadenza si rifanno i passi 4 e 6.
