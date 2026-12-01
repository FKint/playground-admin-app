[![CI](https://github.com/FKint/playground-admin-app/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/FKint/playground-admin-app/actions/workflows/ci.yml?query=branch%3Amaster)

# Playground admin web app using Laravel

## Development

### Dev container (VS Code / Codespaces)

* Open the repository in VS Code and run **Dev Containers: Reopen in Container**. This starts the workspace container (PHP 8.5, Composer, Node 24, Yarn), MySQL 8.4, phpMyAdmin and Selenium (`.devcontainer/`).
* On first creation, `.devcontainer/post-create.sh` installs the Composer and Yarn dependencies, builds the assets, writes `app/.env` (MySQL) and `app/.env.dusk.local` (Dusk), and migrates and seeds the database (it seeds only when the database is empty).
* Commands below run in the `app/` folder of the container terminal:
    * Web app: `php artisan serve --host=0.0.0.0 --port=8000`, then open `http://localhost:8000`. Use `yarn watch` (`vite build --watch`) to rebuild the assets on change, or `yarn dev` for the Vite dev server with hot reload.
    * Unit tests: `vendor/bin/phpunit`
    * Dusk tests: keep `php artisan serve --host=0.0.0.0 --port=8000` running, then run `php artisan dusk`. During the run, Dusk swaps in `.env.dusk.local` (SQLite). The browser is visible through the forwarded Selenium noVNC port 7900 (password `secret`).
    * Linting: `../tools/php-cs-fixer/vendor/bin/php-cs-fixer fix --dry-run --diff .`
* The Claude Code VS Code extension is installed in the container; sign in once. The login lives in the `playground-claude-config` Docker volume (`CLAUDE_CONFIG_DIR`), so it survives rebuilds and is shared by all checkouts and worktrees.
* The GitHub CLI is installed too; run `gh auth login` once. That login lives in the `playground-gh-config` Docker volume (`GH_CONFIG_DIR`) and is likewise shared across rebuilds and checkouts.
* phpMyAdmin is available on the forwarded `phpmyadmin:80` port.
* Each checkout or git worktree gets its own containers and volumes (`<folder>_devcontainer`), so several branches can run side by side and git works in worktrees too. The checkout is mounted at the same path as on the host.
* `vendor`, `node_modules` and the database are stored in Docker volumes. To start over, rebuild the container and delete the `<folder>_devcontainer_*` volumes.

### Local development instance

* Copy `.env.example` to `.env` and `.laravel.env.development.example` to `.laravel.env.development`.
* Run `docker compose -f docker/docker-compose.yml.development --project-name development --project-directory . up --build`
* Open a shell in the container (e.g. `docker exec -it development-app-1 /bin/bash`)
* Run `php artisan migrate:refresh --seed` to build the database tables and fill it with initial data. Run `php artisan migrate` if the database already exists and you only want to update the schema.
* The web application runs on port 21000 (`http://localhost:21000`) of the host OS. PHPMyAdmin runs on port 21001 (`http://localhost:21001`).
* The `vendor` and `node_modules` folders are not synchronized to the host file system. The best way to update these is to rebuild the containers after updating the `composer.json`, `composer.lock`, `package.json` or `yarn.lock` files. 
* Updating the PHP packages (`composer.json` and `composer.lock`) is best done using a composer container: ```docker run -it -v "`pwd`/app:/app" composer /bin/sh```. This will also update the `vendor` folder on the host file system. Mount the individual files to speed up the process. Run `composer update`. *Note: check docker/Dockerfile for the exact composer image version.*
* Updating the NPM packages (`package.json` or `yarn.lock`) is best done using a `node:21.5.0-alpine3.18` container: ```docker run -it -v "`pwd`/app:/opt/app" node:21.5.0-alpine3.18 /bin/sh```. This will also update the `node_modules` folder on the host file system. Mount the individual files to speed up the process. Run `yarn upgrade`. *Note: check docker/Dockerfile for the exact node image version.*


### Run tests (local)
* Run `docker compose -f docker/docker-compose.yml.dusk-testing --project-name dusk-tests --project-directory . up --build` to set up the selenium container and the Laravel server.
* Dusk tests: in a separate terminal, run `docker exec -it dusk-tests-app-container-1 php artisan dusk`
* Unit tests: in a separate terminal, run `docker exec -it dusk-tests-app-container-1 ./vendor/phpunit/phpunit/phpunit`

## Production

### System setup

#### Firewall
* `ufw allow 80` and `ufw allow 443`.
* `ufw allow from 127.0.0.1 to 127.0.0.1 port 21306 proto tcp`
* `ufw allow from 127.0.0.1 to 127.0.0.1 port 21001 proto tcp`

#### Certbot
Certbot runs on the host, not in Docker. It uses the `standalone` authenticator, which needs port 80, so the hooks stop the `nginx` container before a renewal and start it again afterwards. nginx reads the certificates through the `${LE_DIR}:/etc/letsencrypt:ro` mount (`LE_DIR=/etc/letsencrypt` in `.env`), so restarting it loads the new certificate.

* Install Ubuntu's own package: `apt-get update && apt-get install -y certbot` (4.0 on the server). Remove the old `ppa:certbot/certbot` first if present (`add-apt-repository --remove ppa:certbot/certbot`); it is deprecated. Also remove any `certbot renew` line from root's crontab (older instructions added one). The official snap (`snap install --classic certbot`) also works, but the droplet timed out reaching the snap store.
* Request the certificate (one `-d` per domain on the certificate):
    ```
    certbot certonly --authenticator standalone -d admin.jokkebrok.be \
      --pre-hook  "docker compose -f /root/playground-admin-app/docker/docker-compose.yml.production --project-name playgroundadminapp --project-directory /root/playground-admin-app stop nginx" \
      --post-hook "docker compose -f /root/playground-admin-app/docker/docker-compose.yml.production --project-name playgroundadminapp --project-directory /root/playground-admin-app start nginx"
    ```
* Automatic renewal: the package installs the systemd timer `certbot.timer`, which runs `certbot renew` twice a day; no cron entry is needed (`/etc/cron.d/certbot` does nothing on systemd hosts). Check with `systemctl list-timers --all | grep certbot`; past runs: `journalctl -u certbot.service`.
* Renewal timing: certbot 4.0 renews with a third of the lifetime left (30 days for 90-day certificates), or earlier if Let's Encrypt asks for it via ACME Renewal Information (ARI). Don't set `renew_before_expiry` in the `.conf` file: it overrides both.
* Test a renewal: `certbot renew --dry-run` (runs the hooks too, so nginx is down for a few seconds). Check the expiry dates with `certbot certificates`.
* The hooks are saved in `/etc/letsencrypt/renewal/admin.jokkebrok.be.conf` (`pre_hook`, `post_hook`) when the certificate is first issued; changing this readme does not change them. To change them: `certbot reconfigure --cert-name admin.jokkebrok.be --pre-hook "..." --post-hook "..."` (certbot 2.3+, runs a test renewal first), or edit the `.conf` file and run `certbot renew --dry-run`.
* Remove a domain: `certbot delete --cert-name <name>` if it has its own certificate; if it is one of several names on a certificate, re-run `certbot certonly --cert-name admin.jokkebrok.be` with `-d` for each domain to keep. nginx itself does not list the domains (`server_name localhost`, `default_server`): every name visitors use must be on the certificate, and `APP_URL` in `.laravel.env.production` should be the main domain.
* Troubleshooting: *Could not bind TCP port 80* means nginx was still running, usually because the pre-hook failed (see `/var/log/letsencrypt/letsencrypt.log`). The hooks must use `docker compose` (v2) with `--project-directory`; old hooks with `docker-compose` (v1) and `--project-dir` fail with *Unsupported config option for services*. *Hook 'pre-hook' ran with error output: Container ... Stopping/Stopped* is normal: `docker compose` prints its progress on stderr.

#### Certificate expiry monitoring
Let's Encrypt no longer sends expiry emails (since June 2025). Expiry is monitored externally with TrackSSL (free plan), which emails an alert 21 days before expiry: certbot renews at 30 days left, so an alert means renewals have failed for 9 days. An external monitor also covers the case where the whole server is down. If Let's Encrypt moves to shorter-lived certificates (e.g. 64 days, renewed at ~21 days left), lower the alert to ~10 days.

Alternative (not set up): `deployment-scripts/check-cert-expiry.sh` on the server checks the certificate nginx actually serves and sends an email when it expires within 21 days (certbot renews at 30 days left, so renewals have then failed for 9 days) or cannot be read.

* Install a mailer: `apt-get install -y msmtp-mta` (provides `/usr/sbin/sendmail`).
* Configure `/etc/msmtprc` (`chmod 600`; never commit the password) with an email provider's SMTP account. DigitalOcean blocks outgoing ports 25, 465 and 587 on droplets, so use the provider's port 2525 (e.g. Mailgun, SendGrid, Brevo):
    ```
    defaults
    auth on
    tls on
    tls_trust_file /etc/ssl/certs/ca-certificates.crt
    syslog LOG_MAIL

    account default
    host smtp.example.com
    port 2525
    from alerts@jokkebrok.be
    user <smtp user>
    password <smtp password>
    ```
* Test the mailer: `printf 'Subject: test\n\nTest mail\n' | sendmail you@example.com`
* Test the script: `/root/playground-admin-app/deployment-scripts/check-cert-expiry.sh admin.jokkebrok.be you@example.com 365` always sends a mail (certificates last 90 days); without the `365` it should send nothing.
* Schedule it (`crontab -e` as root): `0 7 * * * /root/playground-admin-app/deployment-scripts/check-cert-expiry.sh admin.jokkebrok.be you@example.com`

#### Configuration
* Configure a `.env` file.
* Configure a `.laravel.env.production` file.
* In the container: run `php artisan key:generate`.
* In the container: run `php artisan migrate`.
* In the container: run `php artisan config:cache`.
* In the container: run `php artisan cache:clear`.
* (Not supported yet) In the container: run `php artisan route:cache`.

## Update (docker compose production): script
* `./deploy_prod.sh` (or `./deploy_prod.sh update`): pulls the images, recreates changed containers, runs migrations and caches, then verifies and lists whether every service runs the latest image (`UP-TO-DATE`, `STALE-CONTAINER`, `OUTDATED`, `REGISTRY-ERROR`, `NOT-RUNNING`).
* `./deploy_prod.sh verify`: read-only check only. Exits non-zero if any service is not up to date.
* Both modes also print the versions of the software running inside the containers (php-fpm, Laravel, nginx, MySQL, Redis, phpMyAdmin), queried with `exec`, not taken from image tags. This part is informational and does not affect the exit code; a container that cannot be queried shows `unknown`.

## Update (docker compose production) with longer downtime
* `git pull`: This only affects the docker-compose.yml.production file. The images are pulled from Docker Hub.
* `docker compose -f docker/docker-compose.yml.production --project-name playgroundadminapp --project-directory . pull`
* `docker compose -f docker/docker-compose.yml.production --project-name playgroundadminapp --project-directory . up -d`
* In the app container: run `php artisan migrate`
* In the app container: run `php artisan config:cache`.
* In the app container: run `php artisan route:cache`.

## Access PHPMyAdmin 
* `ssh root@admin.jokkebrok.be -L 22001:localhost:21001 -N`
* Visit `http://localhost:22001`

## Access MySQL
* `ssh root@admin.jokkebrok.be -L 22306:localhost:21306 -N`
* Connect to MySQL at `localhost:22306`

### MySQL password authentication
* New accounts use `caching_sha2_password` (the app's `pdo_mysql`/mysqlnd supports it natively; no app config needed).
* Migrate an existing `mysql_native_password` account with `deployment-scripts/migrate-mysql-auth.sh [compose-file] [user] [host]` (defaults: production compose file, the app account, `%`). It is idempotent; set `NEW_PASSWORD` to migrate an account other than the app account. Manual equivalent: `ALTER USER 'user'@'%' IDENTIFIED WITH caching_sha2_password BY 'password';`

## Dev recommendations

### PHP Formatting
* ```docker run -it -v "`pwd`:/project" composer /bin/sh```
* ```composer install --working-dir=tools/php-cs-fixer```
* ```tools/php-cs-fixer/vendor/bin/php-cs-fixer fix --config=app/.php-cs-fixer.dist.php```
* Suggested pre-commit hook: 

```bash
#!/bin/bash
tools/php-cs-fixer/vendor/bin/php-cs-fixer fix --dry-run --diff app
RESULT=$?
if [ "$RESULT" -eq "0" ]; then
  exit 0;
else
  echo "PHP CS Fixer found errors which prevented this commit from succeeding.";
  echo "Run `tools/php-cs-fixer/vendor/bin/php-cs-fixer fix --config=app/.php-cs-fixer.dist.php` to fix.";
  exit $RESULT;
fi;
```

## License
This project (and the Laravel framework too) is open-sourced software licensed under the [MIT license](http://opensource.org/licenses/MIT).
