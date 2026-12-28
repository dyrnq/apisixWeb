# apisixWeb

<img src="docs/images/logo.png" alt="apisixWeb" width="300" height="300">

<!-- TOC -->

- [apisixWeb](#apisixweb)
  - [description](#description)
  - [features](#features)
  - [docker](#docker)
  - [build](#build)
  - [run](#run)
    - [install jdk](#install-jdk)
    - [install apisix](#install-apisix)
    - [run apisixWeb](#run-apisixweb)
  - [e2e test](#e2e-test)

<!-- /TOC -->

## description

apisixWeb is a webui interface of Apisix. This project uses the management API of apisix (that is, the data plane API) to realize the business operation of the apisix instance!

The ultimate purpose is using Apisix to take over the traffic ports of the website, 80 and 443. Use best practices for website traffic management, efficiently and conveniently.

Inspired by [nginxWebUI](https://gitee.com/cym1102/nginxWebUI).

## features

- Add, delete, modify Routes, StreamRoutes, SSL... based on Apisix management APIs.
- Multiple Apisix instance management.
- Batch delete rules.
- Clear all rules with one click.
- Rawdata import and export.
- Implementing DNS-01 certificate application using acme.sh.
- Implementing HTTP-01 certificate application with acme4j.
- Self signed certificate management.
- Automatic renewal of expired certificates.
- Deploy management based on yaml files.

<img src="docs/images/screenshot-1.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-2.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-3.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-4.png" alt="apisixWeb" width="589" height="310">

## docker

```bash
# create persistence data directory for apisixWeb
mkdir -p $HOME/apisixWeb
chown -R 1000:1000 $HOME/apisixWeb
# gen a new jwt secret replace default IDP32XTulsVIUZU+srFEUC9Lhu1wV+nd8iCJPoPA2zSFVAtWhCgpMEymxy5wFAZKMB9yROX31UjDzjwL66r1RA==
docker run -it --rm --entrypoint="" dyrnq/apisixweb:latest-jre21 bash -c "java -jar /app/apisixWeb.jar cli jwt"

# rm old apisixweb continer
docker rm -f apisixweb >/dev/null 2>&1

# run new apisixweb continer
docker run \
--name apisixweb \
-d \
--restart always \
-v $HOME/apisixWeb:/app/apisixWeb \
-p 8080:8080 \
-e TZ="Asia/Shanghai" \
-e SERVER_PORT="8080" \
-e SERVER_SESSION_TIMEOUT="172800" \
-e JWT_SECRET="IDP32XTulsVIUZU+srFEUC9Lhu1wV+nd8iCJPoPA2zSFVAtWhCgpMEymxy5wFAZKMB9yROX31UjDzjwL66r1RA==" \
-e JAVA_OPTS="-server -Xms512m -Xmx512m -Djava.awt.headless=true -Dfile.encoding=UTF-8 -Duser.timezone=Asia/Shanghai -Djava.net.preferIPv4Stack=true" \
dyrnq/apisixweb:latest-jre21
```

## build

```bash
git clone git@gitee.com:dyrnq/apisixWeb.git
cd apisixWeb
./mvnw -s ./settings.xml clean package -Dmaven.test.skip=true
```

## run

### install jdk

Ubuntu

```bash
apt update
apt install openjdk-21-jdk -y
# apt install openjdk-11-jdk -y
```

Centos

```bash
yum install -y java-21-openjdk
# yum install -y java-11-openjdk
```

### install apisix

<https://apisix.apache.org/docs/apisix/installation-guide/>

### run apisixWeb

```bash
wget https://a.dyrnq.com/apisixWeb/f/latest/apisixWeb.jar
```

```bash
java -jar apisixWeb.jar
```

run with more cmd-opts

```bash
java \
-server \
-Xms512m \
-Xmx512m \
-Djava.awt.headless=true \
-Dfile.encoding=UTF-8 \
-Duser.timezone=Asia/Shanghai \
-Djava.net.preferIPv4Stack=true \
-jar apisixWeb.jar \
--server.port=3333 \
--server.session.timeout=172800
```

run with systemd

```bash
vim /etc/systemd/system/apisixWeb.service
```

```bash
[Unit]
Description=apisixWeb
After=syslog.target network.target

[Service]
Type=simple
Environment="PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/java/bin"
TimeoutStartSec=30
TimeoutStopSec=20
ExecStart=/usr/bin/java \
  -server \
  -Xms512m \
  -Xmx512m \
  -Dfile.encoding=UTF-8 \
  -Duser.timezone=Asia/Shanghai \
  -Djava.net.preferIPv4Stack=true \
  -jar /data/apisixWeb/apisixWeb.jar \
  --server.port=3333 \
  --server.session.timeout=172800
ExecStop=/bin/kill -s TERM $MAINPID
Restart=always
LimitNOFILE=infinity
LimitNPROC=infinity
LimitCORE=infinity
TasksMax=infinity
[Install]
WantedBy=multi-user.target
```

```bash
systemctl daemon-reload
if systemctl is-active apisixWeb &>/dev/null; then
    systemctl restart apisixWeb
else
    systemctl enable --now apisixWeb
fi
systemctl status -l apisixWeb --no-pager
```

Change default session jwt secret

```bash
java -jar apisixWeb-1.0.0.jar cli jwt
```

Then pass `--jwt.secret=your-secret` to `java -jar`.

Parameter description (all are optional)

| Parameter                    | Meaning                                        | Default         |
|------------------------------|------------------------------------------------|-----------------|
| --server.port                | http server port                               | 8080            |
| --project.home               | project home dir, storing db, cert, logs, etc. | $HOME/apisixWeb |
| --spring.database.type       | optional h2, mysql, sqlite, postgresql         | h2              |
| --spring.datasource.url      | datasource url                                 |                 |
| --spring.datasource.username | datasource username                            |                 |
| --spring.datasource.password | datasource password                            |                 |
| --solon.scheduling.job.cert-renew.cron | cron of the certificate renewal task  | 0 0 2 * * ?     |


Supports environment variables

| Variable Name                        | Meaning                                       | Default Value    |
|--------------------------------------|-----------------------------------------------|------------------|
| SERVER_PORT                          | Server port                                   | 8080             |
| PROJECT_HOME                         | Data directory                                | $HOME/apisixWeb  |
| SPRING_DATABASE_TYPE                 | Database type (h2, mysql, sqlite, postgresql) | h2               |
| SPRING_DATASOURCE_URL                | Database URL                                  |                  |
| SPRING_DATASOURCE_USERNAME           | Database username                             |                  |
| SPRING_DATASOURCE_PASSWORD           | Database password                             |                  |
| JWT_SECRET                           | jwt secret                                    |                  |
| SERVER_SESSION_TIMEOUT                | session timeout                               | 7200             |

## e2e test

The cases under `scripts/e2e/` drive apisixWeb through its own REST api and then
check what that did to apisix: the admin api has to show the change and the
proxy port has to serve the traffic.

```bash
# needs docker, a jdk 21 and the ports 2379, 2380, 9080, 9100, 9180, 9443,
# 19000, 19001 and 28080 free
./scripts/e2e/run-e2e.sh

# a single case
./scripts/e2e/run-e2e.sh 04
```

The suite starts etcd, apisix, an upstream, an object storage and apisixWeb
itself, and removes them again when it is done.

The suite has 22 cases:

| Case                       | What it checks                                                    |
|----------------------------|-------------------------------------------------------------------|
| 01-auth                    | the login of the app and the token in the cookie                  |
| 02-instance                | the apisix instances of the app                                   |
| 03-route-crud              | the routes in apisix: write, read, change, delete                 |
| 04-traffic                 | the traffic through the proxy port of apisix                      |
| 05-service-upstream        | the services and the upstreams                                    |
| 06-export-import           | the export and the import of the resources                        |
| 07-silo                    | the object storage of the app                                     |
| 08-cert-renew              | the renewal of the certificates                                   |
| 09-deploy                  | the deploy table of the app                                       |
| 10-user                    | the user table: add, log in, change the password, delete          |
| 11-ca-cert                 | the ca and the cert table: the sign of the certificate            |
| 12-manifest                | the manifest table and the deploy of a yaml                       |
| 13-consumer                | the consumers and the key-auth plugin                             |
| 14-plugin-config-global-rule | the plugin configs and the global rules                         |
| 15-ssl                     | the ssl objects and the https port of apisix                      |
| 16-stream-route            | the stream routes - the tcp traffic of apisix                     |
| 17-resources               | the protos, the credentials, the consumer groups, the secrets    |
| 18-admin-pages             | the endpoints every page of the app uses                          |
| 19-plugins-data-plane      | the plugins really change the answer of the proxy                 |
| 20-errors                  | the app reports a failure instead of saying ok                    |
| 21-paging                  | the paging of the list endpoints stays inside what apisix takes  |
| 22-credential-paging       | the credentials are paged, with a consumer and without one      |

| Variable                 | Meaning                                                     |
|--------------------------|-------------------------------------------------------------|
| E2E_JAR                  | the apisixWeb jar to test, built from target/ when missing   |
| E2E_DB                   | the database backend of the leg, h2 by default                |
| E2E_ETCD_PORT            | the port etcd listens on, 2379 by default                    |
| E2E_ETCD_PEER_PORT       | the peer port of etcd, 2380 by default                       |
| E2E_SKIP_SILO=1          | leave the object storage out of the stack                    |
| E2E_KEEP_STACK=1         | keep the containers running after the suite                  |

The `e2e` workflow runs the same suite: on every push to `main` or to a
`feat/**` branch, on every pull request, and on demand from the Actions tab.

### the databases

The whole suite runs against every database the app supports - one leg per
backend. The migrations, the orm and the queries of the cases have to work on
all of them: a backend that is only asked "does the app start" can still
break the business logic.

```bash
# one leg, h2 by default
E2E_DB=postgresql ./scripts/e2e/run-e2e.sh

# every leg, one after the other
E2E_DB=all ./scripts/e2e/run-e2e.sh
```

| Leg        | `spring.database.type` | the database                                  |
|------------|------------------------|-----------------------------------------------|
| h2         | h2                     | an embedded file in the project home          |
| sqlite     | sqlite                 | an embedded file in the project home          |
| postgresql | postgresql             | postgres:16-alpine in docker, port 35432      |
| mysql57    | mysql                  | mysql:5.7 in docker, port 33306               |
| mysql8     | mysql                  | mysql:8.4 in docker, port 33307               |

Every leg starts a stack of its own and the database is created without a
volume, so the migrations run on an empty database every time and a leg never
sees what the one before it left behind.

The `e2e` workflow runs the same suite in five legs - one per backend - in
parallel, each on a runner of its own.