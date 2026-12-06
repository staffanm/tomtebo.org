#!/bin/bash
# One-time setup of tomtebo.org on the web server. Run it on the server, as a user with sudo.
# It makes the nginx site, requests the Let's Encrypt certificate, installs the deploy hook and copies the site.
# It needs deploy/tomtebo.org.nginx and deploy/update-site.sh in the same directory.
#
#   scp deploy/setup.sh deploy/tomtebo.org.nginx deploy/update-site.sh staffan@ludo.tomtebo.org:tomtebo-setup/
#   ssh -t staffan@ludo.tomtebo.org 'bash tomtebo-setup/setup.sh <secret>'
#
# The hook needs the secret of the GitHub webhook of the repository. Give it as the first argument.
#
# The wildcard DNS record covers www.tomtebo.org but not tomtebo.org. While tomtebo.org has no
# DNS record, the certificate covers only www.tomtebo.org. Run the script again after you add the record.
set -euo pipefail

SITE=tomtebo.org
HOOK_ID=update-tomtebo
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HOME/sites/$HOOK_ID.sh

SECRET=${1:-}
if [ -z "$SECRET" ]; then
    echo "usage: setup.sh <secret>"
    exit 1
fi

DOMAINS=(-d "www.$SITE")
if getent hosts "$SITE" >/dev/null; then
    DOMAINS=(-d "$SITE" -d "www.$SITE")
else
    echo "$SITE has no DNS record. The certificate will cover only www.$SITE."
fi

# 1. The nginx site and the certificate. certbot edits the nginx site and adds the HTTPS redirect.
mkdir -p "$HOME/sites/$SITE"
sudo cp "$HERE/$SITE.nginx" "/etc/nginx/sites-available/$SITE"
sudo ln -sf "/etc/nginx/sites-available/$SITE" "/etc/nginx/sites-enabled/$SITE"
sudo nginx -t
sudo systemctl reload nginx
sudo certbot --nginx --redirect --cert-name "$SITE" "${DOMAINS[@]}"

# 2. The deploy hook. Add it, or replace it if it is there. It runs only for a signed push to the deploy branch.
install -m 755 "$HERE/update-site.sh" "$SCRIPT"
HOOK=$(jq -n --arg id "$HOOK_ID" --arg cmd "$SCRIPT" --arg secret "$SECRET" '{
  id: $id,
  "execute-command": $cmd,
  "http-methods": ["POST"],
  "trigger-rule": {and: [
    {match: {type: "payload-hmac-sha256", secret: $secret, parameter: {source: "header", name: "X-Hub-Signature-256"}}},
    {match: {type: "value", value: "refs/heads/deploy", parameter: {source: "payload", name: "ref"}}}
  ]}}')
sudo cp /etc/webhook.conf /etc/webhook.conf.bak
sudo jq --argjson hook "$HOOK" --arg id "$HOOK_ID" 'map(select(.id != $id)) + [$hook]' /etc/webhook.conf.bak | sudo tee /etc/webhook.conf >/dev/null
sudo systemctl restart webhook

# 3. The first copy of the site, from the deploy branch on GitHub.
"$SCRIPT"

echo "Done. https://www.$SITE/ serves the landing page."
