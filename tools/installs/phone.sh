#!/bin/zsh
# phone.sh <checkout>: scripts/install-phone.sh against stand-ins for the keychain, Xcode and the iPhone
R=$(cd $1 && pwd) || exit 1; cd $(dirname $0); openssl req -x509 -newkey rsa:2048 -nodes -keyout /dev/null -out cert.pem -days 30 -subj "/UID=X/CN=Apple Development: test/OU=TESTTEAM12/O=Test/C=US" 2>/dev/null; rm -rf p; mkdir p; cp -R $R/{Sources,scripts,Apps} p/; mkdir -p p/web; cp -R $R/web/public p/web/; export FAKE=$PWD PATH=$PWD/stand-ins:$PATH; t() { echo "== $1"; cp devices-$2.json devices.json; rm -f calls; shift 2; (cd p && env "$@" scripts/install-phone.sh 2>&1); echo "exit $?"; }
t "no certificate" one FAKE_NOCERT=1; t "no iPhone (an iPad, a simulator and an iPhone out of reach don't count)" none A=1; t "two iPhones" two A=1
t "two iPhones, one picked" two PHONE="Second iPhone"; grep -oE "destination id=[^ ]+|install app --device [^ ]+|DEVELOPMENT_TEAM=[^ ]+|xcodegen" calls
t "one iPhone" one A=1; grep -oE "destination id=[^ ]+|install app --device [^ ]+|DEVELOPMENT_TEAM=[^ ]+" calls; t "app ID taken by another team" one FAKE_BUILDFAIL=1; grep -c "install app" calls
t "own app ID" one BUNDLE_ID=com.example.speaker; grep -oE "PRODUCT_BUNDLE_IDENTIFIER=[^ ]+" calls
