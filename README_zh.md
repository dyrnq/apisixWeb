# apisixWeb

<img src="docs/images/logo.png" alt="apisixWeb" width="300" height="300">

<!-- TOC -->

- [apisixWeb](#apisixweb)
  - [描述](#描述)
  - [特色](#特色)
  - [docker](#docker)
  - [构建](#构建)
  - [运行](#运行)
    - [安装 jdk](#安装-jdk)
    - [安装 apisix](#安装-apisix)
    - [运行 apisixWeb](#运行-apisixweb)
  - [e2e 测试](#e2e-测试)

<!-- /TOC -->

## 描述

apisixWeb是一个Apisix的webui界面，该项目使用apisix的管理API（即数据面API）实现了对apisix实例的业务操作!

最终目的是使用Apisix来接管网站的流量端口80和443。使用最佳实践进行网站流量管理，既高效又方便。

灵感来自 [nginxWebUI](https://gitee.com/cym1102/nginxWebUI)。

## 特色

- 增加，删除，修改 Routes，StreamRoutes，SSL... 基于Apisix数据面APIs。
- 多个Apisix实例管理。
- 批量操作。
- 一键删除。
- 原始数据导入导出。
- 使用acme.sh实现https证书的申请（DNS-01）。
- 使用acme4j实现https证书的申请（HTTP-01）。
- 自签名证书管理。
- 过期证书自动重新申请。
- 使用yaml文件来实现规则的部署。

<img src="docs/images/screenshot-1.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-2.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-3.png" alt="apisixWeb" width="589" height="310">

<img src="docs/images/screenshot-4.png" alt="apisixWeb" width="589" height="310">

## docker

```bash
# 创建持久化目录 for apisixWeb
mkdir -p $HOME/apisixWeb
chown -R 1000:1000 $HOME/apisixWeb
# 产生一个新的jwt secret 替换默认的 IDP32XTulsVIUZU+srFEUC9Lhu1wV+nd8iCJPoPA2zSFVAtWhCgpMEymxy5wFAZKMB9yROX31UjDzjwL66r1RA==
docker run -it --rm --entrypoint="" dyrnq/apisixweb:latest-jre21 bash -c "java -jar /app/apisixWeb.jar cli jwt"

# 删除 旧的 apisixweb 容器
docker rm -f apisixweb >/dev/null 2>&1

# 启动 新的 apisixweb 容器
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

## 构建

```bash
git clone git@gitee.com:dyrnq/apisixWeb.git
cd apisixWeb
./mvnw -s ./settings.xml clean package -Dmaven.test.skip=true
```

## 运行

### 安装 jdk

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

### 安装 apisix

<https://apisix.apache.org/docs/apisix/installation-guide/>

### 运行 apisixWeb

```bash
wget https://a.dyrnq.com/apisixWeb/f/latest/apisixWeb.jar
```

```bash
java -jar apisixWeb.jar
```

使用命令行方式的示例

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

使用systemd部署的示例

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

更改默认 session jwt secret

```bash
java -jar apisixWeb-1.0.0.jar cli jwt
```

将参数 `--jwt.secret=your-secret` 增加到 `java -jar`。

参数描述 (都是可选的）

| 参数                         | 含义                               | 默认值          |
|------------------------------|------------------------------------|-----------------|
| --server.port                | 端口                               | 8080            |
| --project.home               | 数据目录                           | $HOME/apisixWeb |
| --spring.database.type       | 可选 h2，mysql，sqlite，postgresql | h2              |
| --spring.datasource.url      | 数据源 url                         |                 |
| --spring.datasource.username | 数据源 username                    |                 |
| --spring.datasource.password | 数据源 password                    |                 |
| --solon.scheduling.job.cert-renew.cron | 证书续签任务的 cron        | 0 0 2 * * ?     |

Supports environment variables

| Variable Name                        | Meaning                                       | Default Value     |
|--------------------------------------|-----------------------------------------------|-------------------|
| SERVER_PORT                          | Server port                                   | 8080              |
| PROJECT_HOME                         | Data directory                                | $HOME/apisixWeb   |
| SPRING_DATABASE_TYPE                 | Database type (h2, mysql, sqlite, postgresql) | h2                |
| SPRING_DATASOURCE_URL                | Database URL                                  |                   |
| SPRING_DATASOURCE_USERNAME           | Database username                             |                   |
| SPRING_DATASOURCE_PASSWORD           | Database password                             |                   |
| JWT_SECRET                           | jwt secret                                    |                   |
| SERVER_SESSION_TIMEOUT                | session timeout                               | 7200              |

## e2e 测试

`scripts/e2e/` 下的测试用例通过 apisixWeb 自己的 REST 接口下发配置，然后检查这些配置在
apisix 上的效果：管理接口里能查到变更，代理端口上也能真正跑通流量。

```bash
# 需要 docker、jdk 21，并保证 2379、2380、9080、9100、9180、9443、19000、
# 19001、28080 端口空闲
./scripts/e2e/run-e2e.sh

# 只跑某一个用例
./scripts/e2e/run-e2e.sh 04
```

测试会自行拉起 etcd、apisix、一个上游服务、一个对象存储以及 apisixWeb，结束后再把它们清理掉。

一共 22 个用例：

| 用例                         | 测什么                                                     |
|------------------------------|----------------------------------------------------------|
| 01-auth                     | 应用的登录和 cookie 里的 token                             |
| 02-instance                 | 应用里的 apisix 实例                                       |
| 03-route-crud               | apisix 里的路由：写入、读取、修改、删除                      |
| 04-traffic                  | 流量真正跑过 apisix 的代理端口                              |
| 05-service-upstream         | service 和 upstream                                        |
| 06-export-import            | 资源的导出和导入                                            |
| 07-silo                     | 应用的对象存储                                              |
| 08-cert-renew               | 证书的续签                                                  |
| 09-deploy                   | 应用库里的 deploy 表                                        |
| 10-user                     | user 表：新增、登录、改密码、删除                            |
| 11-ca-cert                  | ca 表和 cert 表：证书的签发                                 |
| 12-manifest                 | manifest 表和 yaml 的下发                                    |
| 13-consumer                 | consumer 和 key-auth 插件                                   |
| 14-plugin-config-global-rule | pluginConfig 和 globalRule                                 |
| 15-ssl                      | ssl 对象和 apisix 的 https 端口                              |
| 16-stream-route             | 流路由——apisix 的 tcp 流量                                   |
| 17-resources                | proto、credential、consumerGroup、secret                     |
| 18-admin-pages              | 每个页面都要用的那几组接口                                     |
| 19-plugins-data-plane       | 插件真的改变了代理端口的回答                                 |
| 20-errors                   | 出错时应用会报告，而不是谎称成功                              |
| 21-paging                   | 列表接口的分页参数始终落在 apisix 接受的范围内               |
| 22-credential-paging        | 凭据也分页——带消费者和不带消费者两种                         |

| 变量                     | 说明                                          |
|--------------------------|-----------------------------------------------|
| E2E_JAR                  | 被测的 apisixWeb jar，缺省用 target/ 下的构建产物 |
| E2E_DB                   | 这一条腿用的数据库，默认 h2                   |
| E2E_ETCD_PORT            | etcd 的监听端口，默认 2379                    |
| E2E_ETCD_PEER_PORT       | etcd 的对等端口，默认 2380                    |
| E2E_SKIP_SILO=1          | 不启动对象存储                                |
| E2E_KEEP_STACK=1         | 测试结束后保留容器                            |

`e2e` 工作流会在每次 push 到 `main` 或 `feat/**` 分支、每次 pull request 时
自动跑同样的用例，也可以在 Actions 页面手动触发。

### 数据库

整套用例会在 app 支持的每一种数据库上跑一遍——一种后端一条腿。迁移脚本、ORM
生成的 SQL、用例里的查询，在每种后端上都得跑通：只问一句"app 能不能起来"
的后端，业务逻辑照样可能是坏的。

```bash
# 只跑一条腿，默认 h2
E2E_DB=postgresql ./scripts/e2e/run-e2e.sh

# 全部跑一遍，一条接一条
E2E_DB=all ./scripts/e2e/run-e2e.sh
```

| 腿         | `spring.database.type` | 数据库                                   |
|------------|------------------------|------------------------------------------|
| h2         | h2                     | project home 里的嵌入文件                |
| sqlite     | sqlite                 | project home 里的嵌入文件                |
| postgresql | postgresql             | docker 里的 postgres:16-alpine，端口 35432 |
| mysql57    | mysql                  | docker 里的 mysql:5.7，端口 33306         |
| mysql8     | mysql                  | docker 里的 mysql:8.4，端口 33307         |

每条腿都自己起一套栈，数据库不挂 volume，所以迁移每次都跑在空库上，一条腿也
不会看到上一条腿留下的东西。

`e2e` 工作流把同样的用例拆成五条腿并行跑——一种后端一条腿，各占一台 runner。