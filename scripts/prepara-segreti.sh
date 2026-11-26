#!/usr/bin/env bash
# Prepara i valori dei segreti GitHub partendo dai file scaricati da Apple.
#
# Nella cartella (default ~/RitmoCoach-firma) devono esserci:
#   chiave-privata.key         creata da crea-richiesta-certificato.sh
#   *.cer                      certificato "Apple Distribution" scaricato da Apple
#   *.mobileprovision (2)      profili App Store per l'app iPhone e per l'app Watch
#   AuthKey_XXXXXXXXXX.p8      chiave API di App Store Connect
#
# Scrive un file .txt per ogni segreto in <cartella>/segreti/: il contenuto di
# ogni file va incollato nel segreto GitHub con lo stesso nome.
# Uso (da Git Bash):  bash scripts/prepara-segreti.sh [cartella]
set -euo pipefail
export MSYS_NO_PATHCONV=1

DIR="${1:-$HOME/RitmoCoach-firma}"
cd "$DIR"
OUT="segreti"
mkdir -p "$OUT"

fail() { echo "ERRORE: $*" >&2; exit 1; }

# --- Certificato di distribuzione -> .p12 --------------------------------
[ -f chiave-privata.key ] || fail "manca chiave-privata.key (esegui prima crea-richiesta-certificato.sh)"
cer=$(ls -1 *.cer 2>/dev/null | head -n 1) || true
[ -n "$cer" ] || fail "manca il certificato .cer scaricato da Apple"

openssl x509 -inform DER -in "$cer" -out distribuzione.pem 2>/dev/null \
  || openssl x509 -in "$cer" -out distribuzione.pem
cert_key=$(openssl x509 -in distribuzione.pem -noout -pubkey | openssl sha256)
priv_key=$(openssl pkey -in chiave-privata.key -pubout | openssl sha256)
[ "$cert_key" = "$priv_key" ] || fail "il certificato $cer non corrisponde a chiave-privata.key"

password=$(openssl rand -hex 16)
# Cifratura "classica": il portachiavi di macOS non legge sempre i .p12 di OpenSSL 3.
openssl pkcs12 -export -inkey chiave-privata.key -in distribuzione.pem \
  -name "RitmoCoach Distribution" -out distribuzione.p12 -passout "pass:$password" \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
base64 -w0 distribuzione.p12 > "$OUT/DIST_CERT_P12_BASE64.txt"
printf '%s' "$password" > "$OUT/DIST_CERT_P12_PASSWORD.txt"
echo "Certificato: ok ($cer)"

# --- Profili: riconosce quale è dell'app Watch ---------------------------
ios_profile=""
watch_profile=""
team=""
bundle=""
for profile in *.mobileprovision; do
  [ -f "$profile" ] || continue
  plist=$(openssl cms -verify -noverify -inform DER -in "$profile" 2>/dev/null) \
    || plist=$(openssl smime -verify -noverify -inform DER -in "$profile" 2>/dev/null) \
    || fail "non riesco a leggere $profile"
  app_id=$(printf '%s' "$plist" | tr -d '\r' \
    | grep -A1 '<key>application-identifier</key>' | tail -n 1 \
    | sed -E 's/.*<string>(.*)<\/string>.*/\1/')
  profile_team=${app_id%%.*}
  profile_bundle=${app_id#*.}
  if [[ "$profile_bundle" == *.watchkitapp ]]; then
    watch_profile="$profile"
  else
    ios_profile="$profile"
    team="$profile_team"
    bundle="$profile_bundle"
  fi
  echo "Profilo: $profile -> $profile_bundle"
done
[ -n "$ios_profile" ] || fail "manca il profilo dell'app iPhone"
[ -n "$watch_profile" ] || fail "manca il profilo dell'app Watch (bundle che finisce con .watchkitapp)"

base64 -w0 "$ios_profile" > "$OUT/PROFILE_IOS_BASE64.txt"
base64 -w0 "$watch_profile" > "$OUT/PROFILE_WATCH_BASE64.txt"
printf '%s' "$team" > "$OUT/APPLE_TEAM_ID.txt"
printf '%s' "$bundle" > "$OUT/APP_BUNDLE_ID.txt"

# --- Chiave API App Store Connect -----------------------------------------
key=$(ls -1 AuthKey_*.p8 2>/dev/null | head -n 1) || true
if [ -n "$key" ]; then
  cp "$key" "$OUT/ASC_KEY_P8.txt"
  key_id=${key#AuthKey_}
  printf '%s' "${key_id%.p8}" > "$OUT/ASC_KEY_ID.txt"
  echo "Chiave API: ok ($key)"
else
  echo "ATTENZIONE: manca AuthKey_XXXX.p8 (chiave API di App Store Connect)"
fi

echo
echo "Fatto. Valori pronti in: $DIR/$OUT"
echo "Manca solo ASC_ISSUER_ID: lo copi dalla pagina delle chiavi API di App Store Connect."
