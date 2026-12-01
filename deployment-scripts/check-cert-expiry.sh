#!/bin/sh
# Emails a warning when the TLS certificate served for a domain expires within N days, or cannot
# be read at all. Checks what nginx actually serves, so it also catches a renewed certificate that
# was never loaded. Run it daily from cron; see readme.md, "Certbot".
#
# Usage: deployment-scripts/check-cert-expiry.sh <domain> <email> [days]
#   days  default: 21 (certbot renews at 30 days left, so this means renewals have failed for 9 days)
#
# Needs a sendmail-compatible mailer (e.g. the msmtp-mta package).
# For testing, SENDMAIL (mailer command) and CONNECT (host:port to check) can be overridden.
set -eu

USAGE="usage: $0 <domain> <email> [days]"
DOMAIN="${1:?$USAGE}"
TO="${2:?$USAGE}"
DAYS="${3:-21}"
CONNECT="${CONNECT:-$DOMAIN:443}"
SENDMAIL="${SENDMAIL:-/usr/sbin/sendmail}"

CERT=$(echo | timeout 30 openssl s_client -connect "$CONNECT" -servername "$DOMAIN" 2>/dev/null \
  | openssl x509 2>/dev/null) || CERT=""

if [ -z "$CERT" ]; then
  SUBJECT="TLS check failed for $DOMAIN"
  BODY="Could not read the certificate served on $CONNECT."
elif printf '%s\n' "$CERT" | openssl x509 -noout -checkend $((DAYS * 86400)) >/dev/null; then
  exit 0
else
  END=$(printf '%s\n' "$CERT" | openssl x509 -noout -enddate | cut -d= -f2)
  SUBJECT="TLS certificate for $DOMAIN expires $END"
  BODY="The certificate served on $DOMAIN expires on $END, in less than $DAYS days: certbot has not renewed it.
Check: certbot renew --dry-run, /var/log/letsencrypt/letsencrypt.log, systemctl list-timers --all | grep certbot."
fi

printf 'To: %s\nSubject: %s\n\n%s\n' "$TO" "$SUBJECT" "$BODY" | "$SENDMAIL" -t
