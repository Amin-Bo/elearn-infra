#!/bin/sh
# Réglages du bucket, rejoués à chaque démarrage (idempotent) avec l'AWS CLI :
# - CORS : seul le frontend ($APP_ORIGIN) peut envoyer (PUT) et lire (GET) directement avec une URL signée ;
# - cycle de vie : les envois en transit (uploads/) non confirmés sont supprimés après 1 jour.
set -eu
cat > /tmp/cors.json <<EOF
{"CORSRules":[{"AllowedOrigins":["$APP_ORIGIN"],"AllowedMethods":["GET","PUT","HEAD"],"AllowedHeaders":["*"],"ExposeHeaders":["ETag"],"MaxAgeSeconds":3600}]}
EOF
cat > /tmp/lifecycle.json <<'EOF'
{"Rules":[{"ID":"uploads-1-jour","Status":"Enabled","Filter":{"Prefix":"uploads/"},"Expiration":{"Days":1}}]}
EOF
aws --endpoint-url "$S3_ENDPOINT" s3api put-bucket-cors --bucket "$BUCKET" --cors-configuration file:///tmp/cors.json
aws --endpoint-url "$S3_ENDPOINT" s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration file:///tmp/lifecycle.json
echo "Bucket $BUCKET prêt (CORS $APP_ORIGIN, expiration uploads/ 1 jour)"
