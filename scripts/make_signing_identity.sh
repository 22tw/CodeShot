#!/bin/sh
# Cria (uma vez) um certificado local de assinatura de código no Keychain de login.
# Com ele, o macOS reconhece cada nova versão do CodeShot como o MESMO app, e as permissões
# (Gravação de Tela, Acessibilidade, Microfone) não se perdem a cada atualização.
# O certificado só serve para assinar o CodeShot nesta máquina; não é enviado a lugar nenhum.
set -e
NAME="CodeShot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Certificado \"$NAME\" já existe."; exit 0
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<CFG
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CFG
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cfg" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=codeshot-$$
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS" 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS"
security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
# Confiar no certificado só para assinatura de código (o macOS pede sua senha nesta etapa).
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"
echo "Pronto: \"$NAME\" criado. Rode scripts/build_mac.sh de novo."
