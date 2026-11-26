#!/usr/bin/env bash
# Crea la chiave privata e la richiesta di certificato (CSR) da caricare su
# developer.apple.com → Certificates → Apple Distribution.
#
# I file restano FUORI dal repository, in ~/RitmoCoach-firma (o nella cartella indicata).
# Uso (da Git Bash):  bash scripts/crea-richiesta-certificato.sh [cartella]
set -euo pipefail
# Su Git Bash per Windows evita che "/CN=..." venga trasformato in un percorso.
export MSYS_NO_PATHCONV=1

DIR="${1:-$HOME/RitmoCoach-firma}"
mkdir -p "$DIR"
cd "$DIR"

if [ -f chiave-privata.key ]; then
  echo "La chiave privata esiste già: la riuso."
else
  openssl genrsa -out chiave-privata.key 2048 2>/dev/null
  chmod 600 chiave-privata.key
  echo "Creata la chiave privata."
fi

openssl req -new -key chiave-privata.key -out richiesta-certificato.csr \
  -subj "/CN=RitmoCoach Distribution/C=IT"

echo
echo "Pronto: $DIR/richiesta-certificato.csr"
echo "Caricalo su developer.apple.com → Certificates → + → Apple Distribution."
echo "Non condividere mai chiave-privata.key."
