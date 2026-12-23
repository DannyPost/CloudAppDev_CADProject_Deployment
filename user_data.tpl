#!/bin/bash

#CourseReady application installation
#adapted from CAD_deployment-main user_data.tpl

set -euo pipefail

trap 'echo "COURSEREADY_FAILED line $LINENO" > /dev/console' ERR

export DEBIAN_FRONTEND=noninteractive

#update packages and install dependencies
apt-get -o Acquire::Retries=4 update

apt-get -o Acquire::Retries=4 install -y \
  git curl python3-venv nginx nodejs npm openssl

systemctl stop nginx

#create a separate application user
useradd -m -s /bin/bash courseready

cd /home/courseready

runuser -u courseready -- bash -euo pipefail <<'BUILD'

#clone the backend repository
git clone -q https://github.com/DannyPost/CloudAppDev_CADProject_Backend.git backend

git -C backend checkout -q --detach ${backend_sha}

#create the Python virtual environment
python3 -m venv venv

#install backend runtime dependencies
grep -Ev "^(pytest|flake8|httpx2?)($|[=<>])" backend/requirements.txt > runtime.txt

venv/bin/python -m pip install -q -r runtime.txt

#clone the frontend repository
git clone -q https://github.com/DannyPost/CloudAppDev_CADProject_Frontend.git frontend

git -C frontend checkout -q --detach ${frontend_sha}

cd frontend

#install frontend dependencies
npm ci --no-audit --no-fund

#run automated tests
CI=true npm test -- --watchAll=false --runInBand

#create the production frontend
REACT_APP_API_URL=/api GENERATE_SOURCEMAP=false npm run build

BUILD

#create the database directory
install -d -o courseready -g courseready -m 750 /var/lib/courseready

#create the frontend directory
install -d /var/www/courseready

cp -R frontend/build/. /var/www/courseready/

#create the FastAPI system service
cat > /etc/systemd/system/courseready.service <<'SERVICE'
[Unit]
Description=CourseReady FastAPI
After=network.target

[Service]
User=courseready
WorkingDirectory=/home/courseready/backend
Environment=DATABASE_URL=sqlite:////var/lib/courseready/courseready.db
Environment=FRONTEND_ORIGINS=
EnvironmentFile=-/etc/courseready.env
ExecStart=/home/courseready/venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000 --root-path /api
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
UMask=0077

[Install]
WantedBy=multi-user.target
SERVICE

#start the backend
systemctl daemon-reload
systemctl enable --now courseready

#retrieve the public IP address
meta=http://169.254.169.254/latest

token=$(curl -fsS -X PUT \
  -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
  "$meta/api/token")

ip=$(curl -fsS \
  -H "X-aws-ec2-metadata-token: $token" \
  "$meta/meta-data/public-ipv4")

#create a temporary HTTPS certificate for the demonstration
openssl req -x509 -newkey rsa:2048 -nodes -days 14 \
  -subj '/CN=CourseReady Demo' \
  -addext "subjectAltName=IP:$ip" \
  -keyout /etc/ssl/private/courseready.key \
  -out /etc/ssl/certs/courseready.crt

chmod 600 /etc/ssl/private/courseready.key

#configure Nginx
cat > /etc/nginx/sites-available/default <<'WEB'
server {
    listen 443 ssl;

    ssl_certificate /etc/ssl/certs/courseready.crt;
    ssl_certificate_key /etc/ssl/private/courseready.key;

    root /var/www/courseready;
    index index.html;

    location /api/ {
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For $remote_addr;

        proxy_pass http://127.0.0.1:8000/;
    }

    location / {
        try_files $uri $uri/ /index.html;
    }
}
WEB

#start the frontend web server
nginx -t

systemctl enable --now nginx

#check the application is working
check() {
  curl -fsS --noproxy '*' \
    --retry 10 \
    --retry-connrefused \
    --retry-delay 3 \
    --cacert /etc/ssl/certs/courseready.crt \
    --connect-to "$ip:443:127.0.0.1:443" \
    "https://$ip$1"
}

check / | grep -q '<title>CourseReady</title>'

check /api/ | grep -q 'API is running'

check /api/courses/ | python3 -c 'import json,sys; assert isinstance(json.load(sys.stdin),list)'

echo "COURSEREADY_READY $(openssl x509 -in /etc/ssl/certs/courseready.crt -noout -fingerprint -sha256)" > /dev/console