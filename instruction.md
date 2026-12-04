# Лабораторная работа № 4: пошаговое выполнение в Yandex Cloud

Инструкция начинается с твоего текущего состояния: Managed Kubernetes и один рабочий узел уже созданы, приложение ещё не развёрнуто. Основа — требования корневого `README.md` и фактические исходники, манифесты и workflow в этом репозитории. Другие инструкции проекта для составления этого документа не использовались.

В репозитории реализован **вариант v3 — прокат автомобилей**: `gateway`, `cars`, `rental`, `payment`. Ниже везде используются именно этот вариант, namespace `lab4` и ветка `master`, на которую сейчас настроен workflow. Если тебе назначен другой вариант, сначала нужен соответствующий код ЛР № 2 и его тесты: простой замены `v3` недостаточно.

Namespace приложения и доступа CI — **`lab4`**, namespace Ingress Controller — **`ingress-system`**. В workflow, autograding, RBAC и локальных командах для приложения должен быть указан `lab4`.

Команды рассчитаны на **Ubuntu 24.04 и Bash** на твоём компьютере. На worker-ноду по SSH заходить не нужно: Docker, Go, Helm, kubectl и остальные инструменты устанавливаются локально, а Kubernetes запускает контейнеры на узле сам. Если работаешь в Windows, можно установить Ubuntu через `wsl --install -d Ubuntu-24.04` в PowerShell администратора, перезагрузиться и выполнять дальнейшие команды в Ubuntu. При использовании Docker Desktop с интеграцией WSL пропусти установку второго Docker Engine.

Выполняй блоки по порядку. Значения вида `YOUR_...` нужно заменить своими. Если команда завершилась ошибкой, сначала устрани её и только потом переходи дальше. Отдельные проверки могут занимать несколько минут.

## 1. Установить локальные инструменты

### 1.1. Базовые пакеты

Перейди в Bash, даже если обычно пользуешься Zsh:

```bash
bash
sudo apt-get update
sudo apt-get install -y git curl ca-certificates jq openssl unzip python3 gh
set -o pipefail
```

`gh` нужен для настройки переменных и секретов GitHub Actions из терминала. PostgreSQL отдельно на компьютер устанавливать не нужно: он будет контейнером в кластере. Minikube, Terraform и отдельный Postman для этого сценария тоже не требуются.

### 1.2. Docker Engine, Compose и Buildx

Если `docker version`, `docker compose version` и `docker buildx version` уже работают, переходи к следующему пункту. Для новой установки на Ubuntu:

```bash
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

После добавления в группу **выйди из сеанса пользователя и войди снова**, открой терминал и снова выполни `bash`. Группа `docker` даёт расширенные права на локальную машину. Затем проверь:

```bash
docker version
docker compose version
docker buildx version
docker run --rm hello-world
```

Если у тебя уже установлены конфликтующие пакеты `docker.io`, старый `docker-compose` или `podman-docker`, сначала выполни раздел удаления конфликтующих пакетов из [официальной инструкции Docker для Ubuntu](https://docs.docker.com/engine/install/ubuntu/).

### 1.3. Yandex Cloud CLI

```bash
curl -fsSL https://storage.yandexcloud.net/yandexcloud-yc/install.sh \
  -o /tmp/lab4-install-yc.sh
bash /tmp/lab4-install-yc.sh
source "$HOME/yandex-cloud/path.bash.inc"
yc version
yc init
```

В `yc init` авторизуйся своим аккаунтом Yandex Cloud и выбери **облако и каталог, где уже создан кластер**. Следуй ссылке и подсказкам, которые покажет CLI. Токены в репозиторий не записывай. При необходимости снова открыть профиль: `yc init`.

Проверка:

```bash
yc config list
yc managed-kubernetes cluster list
yc managed-kubernetes node-group list
```

Если `yc` исчезает после открытия нового терминала, добавь в `~/.bashrc` строку `source "$HOME/yandex-cloud/path.bash.inc"`. Основание: [установка YC CLI](https://yandex.cloud/ru/docs/cli/operations/install-cli).

### 1.4. Helm 3

Существующий workflow использует Helm `v3.19.5` и флаг `--atomic`. Если Helm ещё не установлен, можно установить ту же версию по командам ниже. Если у тебя уже есть Helm 4, ручные команды из разделов 7 и 8 используют совместимый флаг `--wait`; переустанавливать Helm для них не требуется. В Helm 4 флага `--atomic` нет.

```bash
case "$(uname -m)" in
  x86_64) LAB4_ARCH=amd64 ;;
  aarch64|arm64) LAB4_ARCH=arm64 ;;
  *) echo 'Для этой архитектуры выбери бинарник Helm вручную'; exit 1 ;;
esac

LAB4_HELM_TMP=$(mktemp -d)
LAB4_HELM_ARCHIVE="helm-v3.19.5-linux-${LAB4_ARCH}.tar.gz"
curl -fsSL "https://get.helm.sh/$LAB4_HELM_ARCHIVE" \
  -o "$LAB4_HELM_TMP/$LAB4_HELM_ARCHIVE"
curl -fsSL "https://get.helm.sh/$LAB4_HELM_ARCHIVE.sha256sum" \
  -o "$LAB4_HELM_TMP/checksum"
(cd "$LAB4_HELM_TMP" && sha256sum --check checksum)
tar -xzf "$LAB4_HELM_TMP/$LAB4_HELM_ARCHIVE" -C "$LAB4_HELM_TMP"
sudo install -m 0755 "$LAB4_HELM_TMP/linux-$LAB4_ARCH/helm" /usr/local/bin/helm
helm version --short
```

Проверка контрольной суммы должна завершиться `OK`, версия — начинаться с `v3.19.5`. Источник бинарников: [релиз Helm v3.19.5](https://github.com/helm/helm/releases/tag/v3.19.5).

### 1.5. Go

В `go.mod` сервисов требуется Go 1.23. Для локальной сборки подойдёт установленный Go 1.23 или новее; проверка — `go version`. Если его нет, следующий блок устанавливает актуальный стабильный Go в отдельный каталог пользователя:

```bash
case "$(uname -m)" in
  x86_64) LAB4_ARCH=amd64 ;;
  aarch64|arm64) LAB4_ARCH=arm64 ;;
  *) echo 'Для этой архитектуры установи Go вручную'; exit 1 ;;
esac

LAB4_GO_TMP=$(mktemp -d)
curl -fsSL 'https://go.dev/dl/?mode=json' -o "$LAB4_GO_TMP/releases.json"
LAB4_GO_VERSION=$(jq -er '.[0].version' "$LAB4_GO_TMP/releases.json")
LAB4_GO_FILE=$(jq -er --arg arch "$LAB4_ARCH" \
  '.[0].files[] | select(.os == "linux" and .arch == $arch and .kind == "archive") | .filename' \
  "$LAB4_GO_TMP/releases.json")
LAB4_GO_SHA=$(jq -er --arg file "$LAB4_GO_FILE" \
  '.[0].files[] | select(.filename == $file) | .sha256' \
  "$LAB4_GO_TMP/releases.json")
curl -fsSL "https://go.dev/dl/$LAB4_GO_FILE" -o "$LAB4_GO_TMP/$LAB4_GO_FILE"
printf '%s  %s\n' "$LAB4_GO_SHA" "$LAB4_GO_TMP/$LAB4_GO_FILE" | sha256sum --check
LAB4_GO_DIR="$HOME/.local/opt/lab4/$LAB4_GO_VERSION"
mkdir -p "$LAB4_GO_DIR"
tar -xzf "$LAB4_GO_TMP/$LAB4_GO_FILE" -C "$LAB4_GO_DIR" --strip-components=1
export PATH="$LAB4_GO_DIR/bin:$PATH"
printf '\nexport PATH="%s/bin:$PATH"\n' "$LAB4_GO_DIR" >> "$HOME/.bashrc"
go version
```

В Docker и GitHub Actions версия Go берётся из уже существующих Dockerfile и `go.mod`. Руководство по установке: [Go](https://go.dev/doc/install).

### 1.6. Node.js и Newman

Node нужен для запуска Postman-коллекции через Newman. Установи Node 24, как в workflow:

```bash
curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh \
  -o /tmp/lab4-install-nvm.sh
bash /tmp/lab4-install-nvm.sh
export NVM_DIR="$HOME/.nvm"
source "$NVM_DIR/nvm.sh"
nvm install 24
nvm alias default 24
nvm use 24
npm install --global newman@6.2.2
node --version
npm --version
newman --version
```

При установке через `nvm` запускать `npm` с `sudo` не требуется. Источники: [nvm](https://github.com/nvm-sh/nvm/tree/v0.40.3), [Newman](https://learning.postman.com/docs/reference/newman-cli/command-line-integration-with-newman/).

`kubectl` установим в разделе 3 после определения версии твоего кластера.

## 2. Перейти в проект и задать свои значения

```bash
cd /home/hbk/lab4-template
git status --short
git branch --show-current
git remote -v
gh auth login
```

Если репозиторий у тебя в другом месте, подставь его путь. В `gh auth login` выбери GitHub.com и вход через браузер. Проверь, что `origin` указывает на **твой учебный репозиторий**, куда ты можешь отправлять изменения.

В репозитории уже есть код сервисов из ЛР № 2, Dockerfile, Compose, общий chart `charts/service`, параметры `deploy/values`, PostgreSQL и workflow. Создавать их заново не нужно; проверь, что это твоя нужная реализация ЛР № 2.

Создай каталог для локальных файлов и исключи его из Git:

```bash
mkdir -p .lab4
chmod 700 .lab4
cat >> .gitignore <<'EOF'

# Local lab4 settings and credentials
/.lab4/
/.lab4.env
EOF
```

Узнай идентификаторы:

```bash
yc resource-manager folder list
yc managed-kubernetes cluster list
yc managed-kubernetes node-group list
```

Создай локальный файл параметров, **заменив три значения `YOUR_...`**:

```bash
cat > .lab4.env <<'EOF'
export YC_FOLDER_ID='YOUR_YANDEX_FOLDER_ID'
export YC_CLUSTER_ID='YOUR_KUBERNETES_CLUSTER_ID'
export GITHUB_REPO='YOUR_GITHUB_OWNER/YOUR_REPOSITORY'
export NAMESPACE='lab4'
export VARIANT='v3'
EOF

source .lab4.env
yc config set folder-id "$YC_FOLDER_ID"
yc managed-kubernetes cluster get "$YC_CLUSTER_ID" --format json > .lab4/cluster.json
jq '{id, name, status, master, ip_allocation_policy, network_id}' .lab4/cluster.json
gh repo view "$GITHUB_REPO"
```

Docker Hub login — имя пользователя, не email. `GITHUB_REPO` — `владелец/репозиторий`, без `https://github.com/`.

В новом терминале возвращай рабочие параметры так:

```bash
bash
cd /home/hbk/lab4-template
source .lab4.env
source "$HOME/yandex-cloud/path.bash.inc"
export NVM_DIR="$HOME/.nvm"
source "$NVM_DIR/nvm.sh"
nvm use 24
```

## 3. Установить kubectl и подключиться к кластеру

Выбери `kubectl` той же minor-версии, что и API кластера. Например, для Kubernetes `1.35` нужен клиент ветки `1.35`, а не произвольный последний клиент. Это соответствует [правилам совместимости kubectl](https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/).

```bash
LAB4_KUBE_MINOR=$(jq -er '.master.version' .lab4/cluster.json | sed 's/^v//' | cut -d. -f1,2)
export KUBECTL_VERSION=$(curl -fsSL "https://dl.k8s.io/release/stable-${LAB4_KUBE_MINOR}.txt")
printf 'Версия kubectl: %s\n' "$KUBECTL_VERSION"

case "$(uname -m)" in
  x86_64) LAB4_ARCH=amd64 ;;
  aarch64|arm64) LAB4_ARCH=arm64 ;;
  *) echo 'Для этой архитектуры установи kubectl вручную'; exit 1 ;;
esac

LAB4_KUBECTL_TMP=$(mktemp -d)
curl -fsSL "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$LAB4_ARCH/kubectl" \
  -o "$LAB4_KUBECTL_TMP/kubectl"
curl -fsSL "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$LAB4_ARCH/kubectl.sha256" \
  -o "$LAB4_KUBECTL_TMP/kubectl.sha256"
printf '%s  %s\n' "$(cat "$LAB4_KUBECTL_TMP/kubectl.sha256")" "$LAB4_KUBECTL_TMP/kubectl" \
  | sha256sum --check
sudo install -m 0755 "$LAB4_KUBECTL_TMP/kubectl" /usr/local/bin/kubectl
printf 'export KUBECTL_VERSION=%q\n' "$KUBECTL_VERSION" >> .lab4.env
kubectl version --client
```

На странице кластера в консоли проверь наличие **публичного адреса API master**. Этот адрес нужен твоему компьютеру и GitHub-hosted runner. Внешний адрес Ingress появится отдельно позже.

Если master создан без публичного адреса, команда `--external` не заработает. Такой кластер доступен через `--internal` из его VPC; для CI понадобится runner в этой сети или сетевой туннель. Чтобы дальше выполнить именно приведённый сценарий с обычным GitHub-hosted runner, нужен кластер с публичным API. Возможность выбора публичного доступа описана в [документации подключения Yandex Cloud](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/). Не удаляй действующий кластер, пока не выбрал подходящий вариант доступа.

Для кластера с публичным API:

```bash
yc managed-kubernetes cluster get-credentials "$YC_CLUSTER_ID" --external
kubectl config current-context
kubectl cluster-info
kubectl get nodes -o wide
kubectl auth can-i create namespaces
```

Ожидается твой узел в состоянии `Ready`, а последняя команда должна вернуть `yes`. Для первичной настройки нужны права администратора Kubernetes; в Yandex Cloud это может обеспечиваться ролью `k8s.cluster-api.cluster-admin` на нужном каталоге. Если получаешь `Forbidden`, права должен выдать владелец облака/каталога.

Если видишь timeout, сначала настрой security groups по следующему разделу и повтори проверку.

## 4. Проверить узел и сеть Yandex Cloud

### 4.1. Хватит ли одного узла

Для текущих манифестов можно начать с одного узла, если хватает свободной памяти, CPU и мест для pod. Практический ориентир для этого приложения — узел с 2 vCPU и 4 ГиБ памяти; это ориентир, а не гарантия размещения. В README предлагаются 2–3 worker-ноды. Если преподаватель требует такое число, увеличь группу до нужного размера в консоли: **Managed Kubernetes → кластер → Группы узлов → твоя группа → Изменить → Масштабирование**.

Проверь фактические ресурсы и системные pod:

```bash
kubectl get nodes -o wide
kubectl describe nodes
kubectl -n kube-system get pods
```

В `describe` смотри `Allocatable`, `Allocated resources` и `Events`. С одним узлом тесты будут проверять остановку сервиса `payment`, но не переживание отказа целой виртуальной машины.

### 4.2. Доступ к интернету с worker-ноды

Worker должен скачивать образы из Docker Hub. В консоли **Compute Cloud → Виртуальные машины** найди VM узла и проверь сеть:

- если у неё есть публичный IPv4 и разрешён исходящий трафик, обычно этого достаточно;
- если публичного IPv4 нет, нужен выход через NAT. В VPC создай NAT-шлюз, таблицу маршрутизации с маршрутом `0.0.0.0/0` через этот шлюз и привяжи таблицу к подсети worker-ноды;
- также должен работать DNS. Одно только правило security group исходящий трафик разрешает, но маршрут в интернет не создаёт.

### 4.3. Security groups

В консоли открой **VPC → Группы безопасности**. Проверь группы, которые действительно назначены master и группе узлов. Для удобства можно добавить общую группу для служебного обмена и назначить её обоим. Сохраняй существующие нужные группы при изменении списка.

Необходимые правила для выбранной схемы:

| Где действует | Направление | Протокол/порты | Источник или назначение |
| --- | --- | --- | --- |
| Master и worker, общая служебная группа | Входящий | Любой | Текущая security group |
| Worker | Входящий | Любой | Фактические CIDR pod и services твоего кластера |
| Worker | Входящий | TCP `0–65535` | Предустановленный источник «Проверки состояния балансировщика» |
| Master и worker | Входящий | ICMP | Внутренние диапазоны `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` |
| Master | Входящий | TCP `443`, отдельно TCP `6443` | `0.0.0.0/0` для доступа с компьютера и GitHub-hosted runner |
| Worker | Входящий | TCP `30080`, отдельно TCP `30443` | `0.0.0.0/0`; это фиксированные NodePort нашего Traefik |
| Master и worker | Исходящий | Любой | `0.0.0.0/0` |

CIDR смотри в настройках кластера, не копируй чужие диапазоны. Общая служебная группа должна быть назначена всем участвующим master/worker. Для регионального master учти также подсети всех его зон по официальной документации. API открыт для сетевых подключений GitHub runner с меняющимся IP; вход в Kubernetes всё равно требует авторизации.

NodePort здесь принадлежит **Ingress Controller**; прикладные сервисы остаются `ClusterIP`. Правила: [Yandex Managed Kubernetes security groups](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/security-groups). У NLB сохраняется исходный IP клиента, поэтому для публичного HTTP нужен соответствующий доступ к порту worker: [диагностика NLB](https://yandex.cloud/ru/docs/troubleshooting/network-load-balancer/known-issues/cannot-access-mk8s-pods).

После настройки:

```bash
kubectl cluster-info
kubectl get nodes
kubectl get storageclass
```

Все нужные worker должны быть `Ready`. В списке storage class должен быть `yc-network-hdd`.

## 5. Создать namespace и развернуть PostgreSQL

### 5.1. Namespace

```bash
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl get namespace "$NAMESPACE"
```

Здесь и дальше используется `lab4`. Существующие тесты и workflow тоже настроены на него.

### 5.2. Пароли

Kubernetes Secret — объект кластера для хранения конфиденциальных значений. Здесь нужны четыре Secret с ключом `password`: `postgres-admin` для администратора PostgreSQL и `cars-db`, `rental-db`, `payment-db` для отдельных сервисов. Манифесты читают из них пароли при запуске контейнеров.

В этом разделе namespace уже подставлен: `lab4`. Каждая команда записана отдельно, без переменных окружения и цикла. `openssl rand -hex 24` генерирует случайный пароль из 48 шестнадцатеричных символов, а `tr` удаляет завершающий перевод строки. Пароль сохраняется в локальном файле и загружается в Secret. `--from-file=password=...` означает, что содержимое файла попадёт в ключ `password`.

Выполни весь блок после подключения к кластеру:

```bash
mkdir -p .lab4
chmod 700 .lab4

(
  set -e
  set -o pipefail
  umask 077

  if ! kubectl -n lab4 get secret postgres-admin >/dev/null 2>&1; then
    openssl rand -hex 24 | tr -d '\n' > .lab4/postgres-admin.password
    kubectl -n lab4 create secret generic postgres-admin \
      --from-file=password=.lab4/postgres-admin.password
  fi

  if ! kubectl -n lab4 get secret cars-db >/dev/null 2>&1; then
    openssl rand -hex 24 | tr -d '\n' > .lab4/cars-db.password
    kubectl -n lab4 create secret generic cars-db \
      --from-file=password=.lab4/cars-db.password
  fi

  if ! kubectl -n lab4 get secret rental-db >/dev/null 2>&1; then
    openssl rand -hex 24 | tr -d '\n' > .lab4/rental-db.password
    kubectl -n lab4 create secret generic rental-db \
      --from-file=password=.lab4/rental-db.password
  fi

  if ! kubectl -n lab4 get secret payment-db >/dev/null 2>&1; then
    openssl rand -hex 24 | tr -d '\n' > .lab4/payment-db.password
    kubectl -n lab4 create secret generic payment-db \
      --from-file=password=.lab4/payment-db.password
  fi
)

kubectl -n lab4 get secret postgres-admin cars-db rental-db payment-db
```

Условия `if ! ...; then ... fi` создают только отсутствующие Secret. Если ты уже успешно выполнил прежний блок, секреты будут пропущены. `umask 077` ограничивает доступ к новым файлам их владельцем; `set -e` и `set -o pipefail` останавливают этот блок при ошибке. Скобки ограничивают действие этих настроек блоком команд.

В конце должны отображаться все четыре Secret типа `Opaque`, у каждого `DATA` равно `1`. Случайные пароли подставлять вручную не нужно: они будут сгенерированы командами.

Повторный запуск сохраняет существующие Secret. **После инициализации PostgreSQL нельзя просто заменить пароль в Secret:** пароль роли внутри базы тоже нужно изменить SQL-командой. Инициализационный скрипт запускается только на пустом диске.

### 5.3. Применить манифест с хранилищем Yandex Cloud

В базовом `deploy/postgres/postgres.yaml` указан `cloudru-ssd`. Поэтому для Yandex Cloud применяй **уже существующий overlay**, который заменяет storage class на `yc-network-hdd`:

```bash
kubectl kustomize deploy/yandex-cloud/postgres > .lab4/postgres-rendered.yaml
grep 'storageClassName:' .lab4/postgres-rendered.yaml
kubectl -n "$NAMESPACE" apply -k deploy/yandex-cloud/postgres
kubectl -n "$NAMESPACE" rollout status statefulset/postgres --timeout=5m
kubectl -n "$NAMESPACE" get pods,pvc,svc
```

Ожидается `postgres-0` с `1/1 Running`, PVC `data-postgres-0` со статусом `Bound` и сервис `postgres`. Короткий `Pending` до появления pod допустим: у классов Yandex используется `WaitForFirstConsumer`. См. [классы хранилищ Yandex Cloud](https://yandex.cloud/ru/docs/managed-kubernetes/operations/volumes/manage-storage-class).

Проверка баз:

```bash
kubectl -n "$NAMESPACE" exec postgres-0 -- \
  psql -U postgres -d postgres -c '\l'
kubectl -n "$NAMESPACE" exec postgres-0 -- \
  psql -U postgres -d postgres -c '\du'
```

Должны существовать три отдельные базы и три отдельные роли:

| Сервис | База | Роль | Secret с паролем |
| --- | --- | --- | --- |
| cars | `cars` | `cars` | `cars-db` |
| rental | `rentals` | `rentals` | `rental-db` |
| payment | `payments` | `payments` | `payment-db` |

`gateway` напрямую с PostgreSQL не работает. `init-db.sh` создаёт базы с разными владельцами и отзывает у `PUBLIC` право подключаться к ним.

Проверь, что пользователь cars входит в свою базу:

```bash
kubectl -n "$NAMESPACE" exec postgres-0 -- sh -c \
  'PGPASSWORD="$CARS_DB_PASSWORD" psql -h 127.0.0.1 -U cars -d cars -c "SELECT current_user, current_database();"'
```

Проверка запрета доступа к чужой базе:

```bash
if kubectl -n "$NAMESPACE" exec postgres-0 -- sh -c \
  'PGPASSWORD="$CARS_DB_PASSWORD" psql -h 127.0.0.1 -U cars -d rentals -c "SELECT 1;"'; then
  echo 'ОШИБКА: cars смог подключиться к rentals; проверь права баз'
else
  echo 'Ожидаемый результат: подключение cars к rentals запрещено'
fi
```

Во втором случае ожидается именно ошибка PostgreSQL `permission denied for database`, а не ошибка отсутствия pod или сети.

## 6. Проверить сборку и опубликовать Docker-образы

### 6.1. Сборка Go и unit-тесты

Запускай из корня репозитория:

```bash
(
  set -e
  LAB4_BUILD_DIR=$(mktemp -d)
  for service in cars rental payment gateway; do
    (
      cd "$service"
      go mod download
      go build -o "$LAB4_BUILD_DIR/$service" "./cmd/$service"
      go test ./...
    )
  done
)
```

Для этих unit-тестов отдельный локальный PostgreSQL не нужен. При ошибке сначала исправь код или окружение; такой же этап будет в CI.

### 6.2. Подготовить Docker Hub

На [Docker Hub](https://hub.docker.com/) войди под своим логином **humanbelnik1**. Создай четыре **публичных** репозитория в этом аккаунте:

- `humanbelnik1/lab4-cars`;
- `humanbelnik1/lab4-rental`;
- `humanbelnik1/lab4-payment`;
- `humanbelnik1/lab4-gateway`.

В Docker Home открой **аватар → Account settings → Personal access tokens → Generate new token**. Выбери право **Repo Read & Write** (в некоторых версиях интерфейса — `Read & Write`): токен только с правом чтения не позволяет публиковать образы. Права токенов описаны в [документации Docker](https://docs.docker.com/security/access-tokens/reference/).

Публичность репозиториев нужна потому, что chart сейчас не задаёт `imagePullSecrets`: worker скачивает образы без логина. Регистрируй token как секрет, а не как файл исходного кода.

Выполни вход, указав token в интерактивном поле пароля:

```bash
docker login --username humanbelnik1
```

### 6.3. Собрать и отправить образы

Для ручной сборки используй следующие команды с уже подставленным логином `humanbelnik1` и тегом `manual-1`. Переменные окружения и файл `.lab4.env` для этих команд не нужны. Запускай их из корня репозитория.

Проверь архитектуру worker:

```bash
kubectl get nodes -o 'custom-columns=NAME:.metadata.name,ARCH:.status.nodeInfo.architecture'
```

Ниже указана платформа `linux/amd64`: используй её, если в колонке `ARCH` стоит `amd64`. Если у твоего worker `arm64`, замени во всех четырёх командах `linux/amd64` на `linux/arm64`.

Сборка четырёх образов:

```bash
docker build --platform linux/amd64 -t humanbelnik1/lab4-cars:manual-1 ./cars
docker build --platform linux/amd64 -t humanbelnik1/lab4-rental:manual-1 ./rental
docker build --platform linux/amd64 -t humanbelnik1/lab4-payment:manual-1 ./payment
docker build --platform linux/amd64 -t humanbelnik1/lab4-gateway:manual-1 ./gateway
```

После успешной сборки отправь образы в свой Docker Hub аккаунт:

```bash
docker push humanbelnik1/lab4-cars:manual-1
docker push humanbelnik1/lab4-rental:manual-1
docker push humanbelnik1/lab4-payment:manual-1
docker push humanbelnik1/lab4-gateway:manual-1
```

У всех четырёх образов префикс `humanbelnik1/` и тег `manual-1`. Образ `postgres` при этих командах не собирается и не публикуется. Локальный `docker compose up` для облачного развёртывания не нужен. Прямая ручная сборка через Docker совместима с заданием; в GitHub Actions по-прежнему используется существующий Compose.

Проверка опубликованного образа:

```bash
docker buildx imagetools inspect humanbelnik1/lab4-gateway:manual-1
```

Для следующей ручной версии используй новый тег, например `manual-2`, и подставь его также в команды Helm из раздела 8. Позже GitHub Actions повторит сборку и опубликует четыре образа с тегом SHA коммита.

## 7. Установить Ingress Controller Traefik

Наружу приложение будет доступно по цепочке:

```text
HTTP-клиент → публичный Network Load Balancer → Traefik → Ingress gateway
           → Service gateway (ClusterIP:8080) → pod gateway
           → внутренние Service cars/rental/payment → PostgreSQL
```

`LoadBalancer` создаётся только для Ingress Controller. Сам `gateway`, остальные сервисы и PostgreSQL не получают внешних адресов. Так прикладные запросы проходят через требуемый в README Ingress.

### 7.1. Подготовить отдельные values для Yandex Cloud

**Не используй `deploy/traefik-values.yaml`**: там есть аннотация балансировщика Cloud.ru. Создай отдельный файл:

```bash
mkdir -p deploy/yandex-cloud
cat > deploy/yandex-cloud/traefik-values.yaml <<'EOF'
ingressClass:
  enabled: true
  isDefaultClass: false
  name: traefik

providers:
  kubernetesCRD:
    enabled: false
  kubernetesIngress:
    enabled: true
  kubernetesGateway:
    enabled: false

service:
  spec:
    type: LoadBalancer

ports:
  web:
    nodePort: 30080
  websecure:
    nodePort: 30443

resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    memory: 256Mi
EOF
```

В chart Traefik `43.0.0` тип Service задаётся как `service.spec.type`, а не `service.type`. Это структура values самого chart; в итоговом Kubernetes Service поле будет `spec.type: LoadBalancer`. См. [values версии 43.0.0](https://github.com/traefik/traefik-helm-chart/blob/v43.0.0/traefik/values.yaml).

Фиксированные NodePort совпадают с правилами из раздела 4. В Yandex Cloud внешний NLB для `Service: LoadBalancer` создаётся автоматически, отдельный балансировщик руками создавать не нужно. См. [поддерживаемые поля Service в Yandex Cloud](https://yandex.cloud/ru/docs/network-load-balancer/k8s-ref/service).

### 7.2. Установить chart

```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update
helm show chart traefik/traefik --version 43.0.0
```

Здесь подставлена уже выбранная версия chart `43.0.0`; ей нужен Kubernetes `1.30` или новее. Версия chart и версия самого Traefik различаются. Если твой кластер старее, сначала выбери совместимый релиз через `helm search repo traefik/traefik --versions` и проверь его `kubeVersion` командой `helm show chart`.

Перед установкой проверь схему values и рендеринг манифестов. Эта команда не меняет кластер; для твоего Kubernetes `1.35.1`:

```bash
helm template traefik traefik/traefik \
  --namespace ingress-system \
  --version 43.0.0 \
  --kube-version 1.35.1 \
  --values deploy/yandex-cloud/traefik-values.yaml \
  > .lab4/traefik-rendered.yaml
```

Если появляется `at '/service': additional properties 'type' not allowed`, проверь отступы: `type` должен находиться внутри `service.spec`, как в разделе 7.1. Не отключай проверку схемы: исправь values и повтори рендеринг.

Установи Traefik. `--create-namespace` создаёт отдельный namespace `ingress-system` для controller, даже если приложение находится в другом namespace. Флаг `--wait` поддерживается Helm 3 и Helm 4:

```bash
helm upgrade --install traefik traefik/traefik \
  --namespace ingress-system --create-namespace \
  --version 43.0.0 \
  --values deploy/yandex-cloud/traefik-values.yaml \
  --wait --timeout 5m

kubectl get namespace ingress-system

kubectl -n ingress-system rollout status deployment/traefik --timeout=3m
kubectl get ingressclass
kubectl -n ingress-system get svc traefik --watch
```

Дождись IP в колонке `EXTERNAL-IP`, затем останови только просмотр через `Ctrl+C`. `Pending` в первые минуты допустим. Если адрес не появляется, см. диагностику в разделе 13.

Если `helm upgrade` завершился ошибкой, не переходи к получению URL. В частности, `unknown flag: --atomic` означает запуск старой команды для Helm 3 через Helm 4 — выполни исправленную команду выше. Сам `kubectl create namespace` устанавливать controller не будет: нужны и namespace, и успешная установка chart.

Установка и параметры controller: [Traefik в Kubernetes](https://doc.traefik.io/traefik/setup/kubernetes/), [values официального chart](https://github.com/traefik/traefik-helm-chart/blob/master/traefik/values.yaml).

### 7.3. Сохранить внешний URL

Сначала должна успешно завершиться установка из раздела 7.2, а у сервиса Traefik появиться внешний адрес. Если получаешь `namespaces "ingress-system" not found`, вернись к установке controller.

```bash
if LAB4_INGRESS_ADDRESS=$(kubectl -n ingress-system get service traefik -o json \
  | jq -ers '.[0].status.loadBalancer.ingress[0] | (.ip // .hostname // "") | select(type == "string" and length > 0)'); then
  export BASE_URL="http://$LAB4_INGRESS_ADDRESS"
  printf 'export BASE_URL=%q\n' "$BASE_URL" >> .lab4.env
  printf 'Адрес приложения: %s\n' "$BASE_URL"
  curl --max-time 10 -i "$BASE_URL/"
else
  unset BASE_URL LAB4_INGRESS_ADDRESS
  printf 'URL не получен. Проверь установку Traefik и EXTERNAL-IP; адрес не сохранён.\n' >&2
fi
```

На этом этапе `404` от Traefik нормален: controller доступен, а маршрута приложения ещё нет. После следующего раздела `/manage/health` должен возвращать `200`. Используем HTTP и внешний адрес **балансировщика Traefik**, без `:8080` и без `/api/v1` в `BASE_URL`. Собственный домен и TLS для приведённого задания не обязательны.

## 8. Развернуть четыре сервиса через общий Helm chart

Все сервисы устанавливаются из **одного** `charts/service`. Различия задаются `deploy/values/<service>.yaml`: порт, переменные, Secret БД, наличие Ingress.

Сначала проверь chart с параметрами каждого сервиса:

```bash
helm lint charts/service --values deploy/values/cars.yaml
helm lint charts/service --values deploy/values/rental.yaml
helm lint charts/service --values deploy/values/payment.yaml
helm lint charts/service --values deploy/values/gateway.yaml
```

Пример просмотра итогового манифеста gateway с уже подставленным образом:

```bash
helm template gateway charts/service \
  --namespace lab4 \
  --values deploy/values/gateway.yaml \
  --set-string image.repository=humanbelnik1/lab4-gateway \
  --set-string image.tag=manual-1
```

Затем установка. PostgreSQL из раздела 5 должен уже работать:

```bash
helm upgrade --install cars charts/service \
  --namespace lab4 \
  --values deploy/values/cars.yaml \
  --set-string image.repository=humanbelnik1/lab4-cars \
  --set-string image.tag=manual-1 \
  --wait --timeout 5m

helm upgrade --install rental charts/service \
  --namespace lab4 \
  --values deploy/values/rental.yaml \
  --set-string image.repository=humanbelnik1/lab4-rental \
  --set-string image.tag=manual-1 \
  --wait --timeout 5m

helm upgrade --install payment charts/service \
  --namespace lab4 \
  --values deploy/values/payment.yaml \
  --set-string image.repository=humanbelnik1/lab4-payment \
  --set-string image.tag=manual-1 \
  --wait --timeout 5m

helm upgrade --install gateway charts/service \
  --namespace lab4 \
  --values deploy/values/gateway.yaml \
  --set-string image.repository=humanbelnik1/lab4-gateway \
  --set-string image.tag=manual-1 \
  --wait --timeout 5m

helm list --namespace lab4
kubectl -n lab4 get deployments,pods,svc,ingress
kubectl -n lab4 describe ingress gateway
```

Ожидаемый результат:

- четыре Helm release: `cars`, `rental`, `payment`, `gateway`;
- у каждого Deployment одна готовая реплика, плюс работающий `postgres-0`;
- прикладные Service имеют тип `ClusterIP`;
- существует один Ingress `gateway` с классом `traefik`, который ведёт на `gateway:8080`;
- PostgreSQL доступен только внутри кластера.

У Ingress не задан `host`, поэтому можно обращаться прямо по IP балансировщика. Сервисы при запуске сами создают таблицы; `cars` также добавляет начальный автомобиль для тестов. Вручную заливать SQL-схему не требуется.

Проверка с твоего компьютера:

```bash
curl --fail --silent --show-error "$BASE_URL/manage/health"
curl --fail --silent --show-error \
  -H 'X-User-Name: Test Max' \
  "$BASE_URL/api/v1/cars?page=1&size=10&showAll=false" | jq .
```

Ожидается HTTP `200`; во втором ответе — список с начальным автомобилем. До успешной проверки Ingress к CI лучше не переходить.

## 9. Запустить полный сценарий отказоустойчивости

Запускай из корня проекта, когда `BASE_URL` уже экспортирован:

```bash
chmod +x scripts/test-script.sh
./scripts/test-script.sh v3 payment lab4
```

Аргументы означают:

| Аргумент | Значение |
| --- | --- |
| `v3` | Набор тестов проката автомобилей |
| `payment` | Deployment, который скрипт будет останавливать и запускать |
| `lab4` | Namespace приложения |

Скрипт запускает папку `success`, затем `step1`–`step4`. На нечётных шагах он масштабирует `payment` в `0`, на чётных возвращает исходное число реплик. Тесты обращаются по `BASE_URL` через Ingress. Не меняй `payment` на произвольный сервис: сценарий v3 проверяет именно недоступность платежей.

После завершения сразу проверь код возврата и состояние:

```bash
echo $?
kubectl -n "$NAMESPACE" get deployment payment
kubectl -n "$NAMESPACE" get pods
```

Нужен код `0`, отсутствие проваленных assertions во всех этапах и восстановленная реплика `payment`. Не запускай этот сценарий одновременно локально и в CI: оба запуска меняют один Deployment и данные.

При аварийном прерывании скрипт старается восстановить исходные реплики. Если payment всё-таки остался выключен, восстанови вручную:

```bash
kubectl -n "$NAMESPACE" scale deployment payment --replicas=1
kubectl -n "$NAMESPACE" rollout status deployment/payment --timeout=3m
```

## 10. Настроить доступ GitHub Actions к Kubernetes

### 10.1. Создать Kubernetes ServiceAccount и права

Обычный kubeconfig, полученный через `yc get-credentials`, использует локальный `yc` для входа. Просто копировать его в GitHub Secret недостаточно. Для этого workflow подготовим отдельный kubeconfig с токеном Kubernetes ServiceAccount.

Выполняй команды в своём административном контексте:

```bash
kubectl config current-context
kubectl -n "$NAMESPACE" apply -f deploy/ci-rbac.yaml
kubectl -n "$NAMESPACE" get serviceaccount lab4-deployer
kubectl -n "$NAMESPACE" get role,rolebinding
```

`deploy/ci-rbac.yaml` даёт `lab4-deployer` права устанавливать релизы в `lab4`, читать pod и масштабировать Deployment для теста. Разворачивать Traefik, создавать namespace и PostgreSQL от имени CI не нужно: они уже настроены вручную. Это **Kubernetes ServiceAccount**, отдельный от сервисных аккаунтов Yandex IAM.

### 10.2. Создать Secret с токеном

```bash
kubectl -n "$NAMESPACE" apply -f - <<'EOF'
apiVersion: v1
kind: Secret
metadata:
  name: lab4-deployer-token
  annotations:
    kubernetes.io/service-account.name: lab4-deployer
type: kubernetes.io/service-account-token
EOF
```

Это вручную созданный постоянный токен для учебного CI. Он хранится только в защищённом локальном файле и GitHub Secret; после завершения работы его нужно отозвать. Однократный `kubectl create token` по умолчанию выдаёт временный токен, который может истечь между прогонами. Схема статического доступа описана в [документации Yandex Cloud](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/create-static-conf); здесь права ограничены namespace вместо полного `cluster-admin`.

### 10.3. Собрать отдельный kubeconfig

Команда `config view --minify` должна выполняться в контексте **твоего Yandex-кластера с внешним API**, проверенном в разделе 3:

```bash
(
  set -e
  umask 077
  kubectl config view --minify --raw -o json > .lab4/current-context.json

  LAB4_CI_TOKEN=''
  for attempt in {1..30}; do
    LAB4_CI_TOKEN=$(kubectl -n "$NAMESPACE" get secret lab4-deployer-token \
      -o jsonpath='{.data.token}' | base64 --decode)
    if [ -n "$LAB4_CI_TOKEN" ]; then break; fi
    sleep 1
  done
  : "${LAB4_CI_TOKEN:?Токен не появился в Secret; проверь ServiceAccount}"
  export LAB4_CI_TOKEN

  python3 - <<'PY'
import json
import os
from pathlib import Path

source = json.loads(Path('.lab4/current-context.json').read_text())
cluster = source['clusters'][0]['cluster']
assert cluster.get('server', '').startswith('https://'), 'Нет HTTPS endpoint'
assert cluster.get('certificate-authority-data'), 'Нет встроенного CA; проверь kubeconfig из YC'
result = {
    'apiVersion': 'v1',
    'kind': 'Config',
    'clusters': [{'name': 'lab4', 'cluster': {
        'server': cluster['server'],
        'certificate-authority-data': cluster['certificate-authority-data'],
    }}],
    'users': [{'name': 'lab4-deployer', 'user': {'token': os.environ['LAB4_CI_TOKEN']}}],
    'contexts': [{'name': 'lab4-ci', 'context': {
        'cluster': 'lab4', 'user': 'lab4-deployer', 'namespace': os.environ['NAMESPACE'],
    }}],
    'current-context': 'lab4-ci',
}
Path('.lab4/ci-kubeconfig.json').write_text(json.dumps(result, indent=2) + '\n')
PY
)
chmod 600 .lab4/ci-kubeconfig.json
```

JSON — допустимый формат kubeconfig. Файл содержит CA, внешний адрес API и token, без зависимости от установленного `yc`.

Проверка доступа от имени CI:

```bash
kubectl --kubeconfig .lab4/ci-kubeconfig.json -n "$NAMESPACE" get pods
kubectl --kubeconfig .lab4/ci-kubeconfig.json -n "$NAMESPACE" auth can-i create deployments
kubectl --kubeconfig .lab4/ci-kubeconfig.json -n "$NAMESPACE" auth can-i update deployments/scale
helm --kubeconfig .lab4/ci-kubeconfig.json list --namespace "$NAMESPACE"
```

Ожидаются список pod, `yes`, `yes` и четыре Helm release. Параметр `--kubeconfig` действует только на конкретную команду; твой административный контекст остаётся доступен для дальнейшей настройки.

## 11. Настроить переменные, секреты и workflow GitHub Actions

### 11.1. Repository Variables

В обновлённом workflow Docker Hub login `humanbelnik1`, версия kubectl `v1.35.1`, версия Helm `v3.19.5` и namespace `lab4` уже подставлены. Из repository variables используется только адрес Ingress:

```bash
gh variable set BASE_URL --repo humanbelnik/lab4-template --body http://153.51.183.245:30080
```

Это публичный IP worker и порт **Traefik**, который обрабатывает Ingress `gateway`. Прикладные сервисы сохраняют тип `ClusterIP`. Через этот адрес предыдущий полный CI-прогон прошёл успешно с исходными assertions и 20-секундным тайм-аутом Newman. Адрес NLB из раздела 7.3 можно использовать для локальной проверки.

Если worker пересоздан и его публичный IP изменился, узнай новый через `kubectl get nodes -o wide` и обнови GitHub variable `BASE_URL`, сохранив порт Traefik `30080`. Дополнительный балансировщик для CI не создаётся.

В интерфейсе GitHub переменная находится в **Settings → Secrets and variables → Actions → Variables**. Ранее созданные variables `DOCKERHUB_USERNAME` и `KUBECTL_VERSION` можно оставить; новая версия workflow использует подставленные значения вместо них.

### 11.2. Repository Secrets

```bash
gh secret set KUBE_CONFIG --repo "$GITHUB_REPO" < .lab4/ci-kubeconfig.json
gh secret set DOCKERHUB_TOKEN --repo "$GITHUB_REPO"
```

Вторая команда попросит ввести Docker Hub Personal Access Token с правом записи. Первый Secret содержит **полный текст kubeconfig**, без дополнительного кодирования всего файла в Base64. Встроенный CA внутри kubeconfig уже закодирован как положено.

Через веб-интерфейс эти значения добавляются в **Settings → Secrets and variables → Actions → Secrets**. Не вставляй токен в workflow, README, values или commit.

Проверка имён:

```bash
gh variable list --repo "$GITHUB_REPO"
gh secret list --repo "$GITHUB_REPO"
```

Для этого нужны права управления Actions secrets/variables в учебном репозитории. Если настройки закрыты организацией, доступ должен дать владелец репозитория.

### 11.3. Структура workflow и шаг Autograding

В `.github/workflows/classroom.yml` используется один job `build` с отображаемым именем **Autograding**, как в исходном примере. Его шаги: установка инструментов, сборка и unit-тесты Go, вход в Docker Hub, сборка и публикация четырёх образов, доступ к кластеру, ожидание PostgreSQL, деплой сервисов, перезапуск Deployment, ожидание rollout, запись адреса в Postman environment, установка Newman и `education/autograding@v1`.

Вместо установки YC CLI с новым IAM-ключом используется уже настроенный Secret `KUBE_CONFIG`. Traefik и PostgreSQL установлены вручную по разделам 5–7. CI работает с приложением в `lab4`; переустановка кластерного controller через этот ServiceAccount не нужна.

У `education/autograding@v1` есть особенность: тестовые процессы получают `PATH` и `HOME`, но не наследуют `KUBECONFIG` и `BASE_URL`. Поэтому шаг `Configure Kubernetes access` сохраняет kubeconfig в стандартный `~/.kube/config`, а `Set test base URL` записывает URL в `v3/postman/environment.json` перед проверкой. Коллекция запросов и assertions сохраняются. Основание: [реализация runner действия](https://github.com/education/autograding/blob/v1/src/runner.ts).

Проверь согласованность:

| Место | Должно быть |
| --- | --- |
| Job `build`, поле `name` | `Autograding` |
| `autograding.json`, поле `run` | `./scripts/test-script.sh v3 payment lab4` |
| Docker Hub login | `humanbelnik1` |
| Префикс образов | `humanbelnik1/lab4` |
| Тег образов | `${{ github.sha }}` |
| Namespace деплоя и тестов | `lab4` |
| Класс существующего Ingress | `traefik` |
| `azure/setup-kubectl` | `version: v1.35.1` |
| `azure/setup-helm` | `version: v3.19.5` |
| Последний шаг | `education/autograding@v1` |

Отдельного шага ожидания `/manage/health` через curl нет. Готовность Deployment ожидается через Helm и `kubectl rollout status`, а доступ через Ingress проверяют Postman-тесты.

Как в предоставленном образце, у шага `Autograding` задано `continue-on-error: true`. Поэтому итоговый зелёный job сам по себе ещё не доказывает прохождение тестов: смотри результат шага и баллы `Points 10/10`. В `pull_request` выполняются сборка и unit-тесты; публикация, облачный деплой и автопроверка выполняются на `master`. Если меняешь ветку на `main`, согласованно измени оба списка `branches` и все условия `refs/heads/master`.

### 11.4. Отправить код и запустить pipeline

Убедись, что Git игнорирует локальные пароли и kubeconfig:

```bash
git check-ignore .lab4.env .lab4/ci-kubeconfig.json
git status --short
```

Обе проверки `check-ignore` должны вывести пути. Добавь исходники и необходимые конфигурации явно:

```bash
git add .gitignore instruction.md docker-compose.yml \
  gateway cars rental payment charts deploy \
  scripts/test-script.sh .github/workflows/classroom.yml \
  .github/classroom/autograding.json v3/postman
git diff --cached --stat
git diff --cached --check
```

Просмотри подготовленные изменения: среди них не должно быть файлов `.lab4`, паролей и токенов. Если собственные изменения README или другие файлы тоже нужны для сдачи, добавь их отдельно после проверки.

```bash
git commit -m "Deploy lab4 v3 to Yandex Managed Kubernetes"
git push origin master
```

Push в `master` автоматически запускает workflow. Открой **GitHub → Actions → GitHub Classroom Workflow**. Для просмотра из терминала:

```bash
gh run list --repo "$GITHUB_REPO" --workflow classroom.yml --branch master --limit 5
```

Возьми ID нужного запуска из списка:

```bash
gh run watch YOUR_RUN_ID --repo "$GITHUB_REPO" --exit-status
```

Для повторного ручного запуска после исправления настроек:

```bash
gh workflow run classroom.yml --repo "$GITHUB_REPO" --ref master
```

В Actions открой job **Autograding** и одноимённый последний шаг. Для успешной сдачи нужны пройденные тесты, сообщение `All tests passed` и баллы `Points 10/10`. При ошибке открой лог конкретного шага:

```bash
gh run view YOUR_RUN_ID --repo "$GITHUB_REPO" --log-failed
```

CI обновляет только сервисы. Он не создаёт namespace, Secret баз, PostgreSQL и Traefik, поэтому ручные разделы нужно выполнить до первого запуска.

## 12. Что проверить и показать на защите

После успешного CI:

```bash
kubectl -n "$NAMESPACE" get deployments,pods,svc,ingress,pvc
helm list --namespace "$NAMESPACE"
kubectl -n "$NAMESPACE" get deployments \
  -o 'custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image'
curl --fail --silent --show-error "$BASE_URL/manage/health"
```

Образы сервисов должны иметь тег SHA коммита последнего успешного деплоя. Ручной `manual-...` после этого использовать для повторного деплоя не нужно, иначе можно вернуть старую версию.

Сохрани для сдачи:

- ссылку на репозиторий и commit;
- ссылку на успешный запуск Actions с прошедшими unit- и Postman-тестами;
- внешний `BASE_URL`, работающий через Ingress;
- вывод с готовыми Deployment, PostgreSQL и PVC;
- общий `charts/service` и четыре разных файла параметров;
- подтверждение трёх отдельных баз/пользователей;
- объяснение теста: `payment` дважды выключается и возвращается, а gateway обрабатывает сбои по сценарию v3.

Соответствие заданию:

| Требование README | Результат |
| --- | --- |
| Код ЛР № 2 | Четыре каталога Go-сервисов |
| Managed Kubernetes и Ingress | Кластер Yandex Cloud, Traefik и Ingress gateway |
| Docker Registry | Четыре публичных репозитория Docker Hub |
| Универсальный Helm chart | Один `charts/service`, различия в values |
| Отдельные базы сервисов | `cars`, `rentals`, `payments`, разные роли и Secret |
| GitHub Actions | Сборка, unit-тесты, Docker push, Helm deploy, облачные тесты |
| Автопроверка варианта | `v3 payment lab4` в autograding и workflow |

**Уточнение к старому тексту README на 4 декабря 2026 года:** GitHub официально объявил о прекращении работы Classroom с 28 августа 2026 года; существующие репозитории при этом сохранены. Поэтому обещание автоматической отметки в старом Classroom Dashboard уже не является надёжным способом сдачи. Для этой инструкции техническое подтверждение — успешный GitHub Actions workflow и его логи; способ регистрации результата в системе курса согласуется с преподавателем. Источник: [официальное объявление GitHub](https://github.com/orgs/community/discussions/205975). Вывод баллов в GitHub сам по себе не подтверждает передачу оценки в учебную систему курса.

## 13. Диагностика типичных ошибок

### Docker: authentication required — access token has insufficient scopes

Это отказ в доступе к репозиторию Docker Registry. При `push` проверь обе причины: имя образа должно начинаться с твоего Docker Hub login, а Personal Access Token должен иметь право записи. Публичность репозитория разрешает скачивание, но не публикацию посторонним пользователям.

Выполни повторный вход под своим логином. В поле `Password` вставь Docker Hub PAT с правом `Repo Read & Write`:

```bash
docker logout
docker login --username humanbelnik1
```

Убедись, что все четыре публичных репозитория созданы в аккаунте `humanbelnik1`, затем повтори команды сборки из раздела 6.3 и публикацию:

```bash
docker push humanbelnik1/lab4-cars:manual-1
docker push humanbelnik1/lab4-rental:manual-1
docker push humanbelnik1/lab4-payment:manual-1
docker push humanbelnik1/lab4-gateway:manual-1
```

После исправления префикса сборку нужно повторить, чтобы Docker создал образы с исправленными именами; ранее собранные слои обычно используются из кэша. Используй `docker login`, `build` и `push` от одного пользователя, без смешивания обычного запуска и `sudo docker`: у них могут быть разные сохранённые учётные данные. Если ошибка возникает ещё на `build`, смотри имя скачиваемого образа в строке `load metadata for ...`: повторный вход также помогает исключить неверные сохранённые credentials для Docker Hub.

Если создавал новый PAT и уже настраивал CI, обнови также repository Secret `DOCKERHUB_TOKEN` в GitHub. Источник по входу с PAT: [Docker](https://docs.docker.com/security/access-tokens/personal-access-tokens/).

### kubectl: timeout / connection refused

```bash
yc managed-kubernetes cluster get "$YC_CLUSTER_ID"
kubectl config current-context
kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'
```

Проверь, что кластер запущен, в kubeconfig внешний endpoint, а security group master разрешает TCP `443/6443`. Если локально работает, а в GitHub Actions timeout, проверь доступ для адресов runner: правило только для домашнего IP ему не подходит. Ошибка `Unauthorized` требует проверки токена; `Forbidden` — проверки RBAC, а не открытия дополнительных портов.

### Pod находится в Pending

```bash
kubectl -n "$NAMESPACE" get pods
kubectl -n "$NAMESPACE" describe pod YOUR_POD_NAME
kubectl -n "$NAMESPACE" get events --sort-by=.lastTimestamp
kubectl describe nodes
```

`Insufficient cpu/memory` или `Too many pods` означает нехватку ресурсов/лимита pod. Увеличь группу узлов или ресурсы узла через консоль и дождись `Ready`. Для ошибок тома проверь PVC и storage class. Не удаляй PVC с нужными данными ради устранения `Pending`.

### PostgreSQL не стартует или PVC не Bound

```bash
kubectl -n "$NAMESPACE" describe pvc data-postgres-0
kubectl -n "$NAMESPACE" describe pod postgres-0
kubectl -n "$NAMESPACE" logs postgres-0 --tail=100
kubectl get storageclass yc-network-hdd
```

В PVC должен быть `yc-network-hdd`, не `cloudru-ssd`. Если раньше успел создать StatefulSet/PVC с другим классом, обычный `apply` не изменит неизменяемые параметры. На пустой базе можно пересоздать ошибочные ресурсы, предварительно проверив отсутствие нужных данных; для существующей базы требуется перенос данных на подходящий том. Также проверь квоту дисков и права сервисного аккаунта кластера на их создание.

### ImagePullBackOff / ErrImagePull

```bash
kubectl -n "$NAMESPACE" describe pod YOUR_POD_NAME
docker buildx imagetools inspect humanbelnik1/lab4-cars:manual-1
```

Проверь имя Docker Hub пользователя, существование конкретного тега, публичность репозитория, архитектуру и доступ worker к интернету. При Docker Hub rate limit можно добавить авторизацию скачивания, но это требует настройки `imagePullSecrets` и в chart. Успешная авторизация Docker в CI сама по себе не авторизует Kubernetes worker.

### CrashLoopBackOff у Go-сервиса

```bash
kubectl -n "$NAMESPACE" logs deployment/cars --tail=100
kubectl -n "$NAMESPACE" logs YOUR_POD_NAME --previous --tail=100
kubectl -n "$NAMESPACE" describe pod YOUR_POD_NAME
```

Подставь проблемный сервис. Проверь готовность PostgreSQL, `DB_HOST=postgres`, имя базы/роли и наличие Secret. `password authentication failed` после изменения Secret обычно означает, что пароль внутри уже созданной базы остался прежним. `OOMKilled` — нехватку памяти и необходимость скорректировать limits/ресурсы.

### У Traefik нет EXTERNAL-IP

```bash
kubectl -n ingress-system describe service traefik
kubectl -n ingress-system get pods
kubectl -n ingress-system get events --sort-by=.lastTimestamp
yc load-balancer network-load-balancer list
```

Смотри ошибки создания NLB в events: квоты публичных адресов/балансировщиков, права IAM сервисного аккаунта кластера, параметры Service. Убедись, что установлен файл `deploy/yandex-cloud/traefik-values.yaml`. Проверь в консоли назначенные роли сервисного аккаунта: для управления ресурсами кластера используется `k8s.clusters.agent`, для публичных адресов — необходимые сетевые права, в том числе `vpc.publicAdmin` по сценарию создания кластера. Изменения прав выполняет владелец каталога, если твоих прав недостаточно.

### Внешний адрес есть, но HTTP не работает

```bash
kubectl -n ingress-system get service traefik -o wide
kubectl -n ingress-system logs deployment/traefik --tail=100
kubectl -n "$NAMESPACE" get ingress gateway -o yaml
kubectl -n "$NAMESPACE" get endpointslice \
  -l kubernetes.io/service-name=gateway
curl --max-time 10 -v "$BASE_URL/manage/health"
```

- Timeout: проверь healthchecks NLB, worker-порты `30080/30443` и security groups.
- `404` от Traefik: проверь Ingress, namespace и `ingressClassName: traefik`.
- `502/503`: проверь готовность pod gateway, endpoints и порт `8080`.
- `/manage/health` отвечает, а API падает: смотри логи gateway и его внутренних сервисов; сам healthcheck ещё не доказывает исправность всей бизнес-операции.

### Helm upgrade завершился timeout

В ручных командах используется `--wait`: после timeout ресурсы остаются в кластере, чтобы можно было посмотреть состояние pod и events. В CI используется Helm 3 с `--atomic`, поэтому неудачная установка или обновление может откатиться и часть неготовых pod уже исчезнет. Смотри events и историю релиза:

```bash
helm -n lab4 history cars
kubectl -n lab4 get events --sort-by=.lastTimestamp
```

Если Helm 4 сообщает `unknown flag: --atomic`, используй ручные команды из разделов 7–8 с `--wait`. Это отдельная ошибка совместимости CLI, не проблема Kubernetes.

### CI: ETIMEDOUT при обращении через Ingress

Тайм-аут установления внешнего соединения нужно отличать от медленного ответа API. В нашем прогоне CI завершался с `ETIMEDOUT` даже на чтении cars, которое не зависит от payment, при готовых pod и `HEALTHY` target у балансировщика. Локально исходный полный сценарий через NLB проходил успешно. Проверка того же сценария в GitHub Actions через публичный порт Traefik на worker также прошла успешно.

Сравнить оба маршрута с твоего компьютера можно так:

```bash
curl --fail --silent --show-error --connect-timeout 5 --max-time 20 \
  --output /dev/null \
  --write-out 'NLB: HTTP=%{http_code}, connect=%{time_connect}, total=%{time_total}\n' \
  http://89.169.149.92/manage/health

curl --fail --silent --show-error --connect-timeout 5 --max-time 20 \
  --output /dev/null \
  --write-out 'Traefik: HTTP=%{http_code}, connect=%{time_connect}, total=%{time_total}\n' \
  http://153.51.183.245:30080/manage/health
```

Для воспроизведения проверенной конфигурации CI:

```bash
gh variable set BASE_URL --repo humanbelnik/lab4-template \
  --body http://153.51.183.245:30080
```

Оба маршрута ведут через Traefik и правило Ingress `gateway`. Порт `30080` не принадлежит прикладному сервису gateway. Коллекция Postman, ожидаемые HTTP-статусы и тайм-аут запроса Newman `20000` мс при исправлении не менялись. Остановка и восстановление payment по-прежнему проверяются на всех четырёх этапах.

### CI: secrets is forbidden в namespace test

Если ошибка содержит `system:serviceaccount:lab4:lab4-deployer`, но заканчивается `in the namespace "test"`, значит вход в кластер выполнен, а команда направлена в другой namespace. Для приложения в `lab4` согласуй следующие значения:

- `.github/workflows/classroom.yml`: `NAMESPACE: lab4`;
- `.github/classroom/autograding.json`: `./scripts/test-script.sh v3 payment lab4`;
- `deploy/ci-rbac.yaml`: namespace ресурсов и ServiceAccount в RoleBinding — `lab4`;
- локальная настройка: `NAMESPACE='lab4'`.

Проверь доступ из административного контекста:

```bash
kubectl auth can-i list secrets \
  --namespace lab4 \
  --as system:serviceaccount:lab4:lab4-deployer
```

Ожидается `yes`. Если получаешь `no`, примени существующий RBAC для приложения от имени администратора:

```bash
kubectl -n lab4 apply -f deploy/ci-rbac.yaml
```

Имя ServiceAccount в ошибке уже соответствует `lab4`, поэтому для исправления namespace в workflow новый токен не требуется. Параметр `--namespace` в команде Helm задаёт namespace независимо от значения по умолчанию в kubeconfig. Существующий `test` можно оставить до отдельной проверки его содержимого; для этой ошибки достаточно исправить конфигурацию и запустить workflow на новом коммите.

### В CI Deploy пропущен или не найдены настройки

Проверь ветку `master`, условие `if` и имена repository variables/secrets. Для чужого fork на `pull_request` секреты обычно не передаются; это не способ запускать привилегированный deploy. Выполняй облачный прогон push или ручным запуском в своём учебном репозитории.

## 14. После защиты: удалить ресурсы и отозвать доступ

Не выполняй этот раздел до окончания проверки преподавателем. Остановка pod не удаляет платные VM, диски, master и NLB.

Если данные нужны, сначала сохрани резервную копию:

```bash
(
  umask 077
  kubectl -n "$NAMESPACE" exec postgres-0 -- pg_dumpall -U postgres \
    > .lab4/postgres-backup.sql
)
```

Отключи последующие деплои и отзови CI-token:

```bash
gh workflow disable classroom.yml --repo "$GITHUB_REPO"
gh secret delete KUBE_CONFIG --repo "$GITHUB_REPO"
gh secret delete DOCKERHUB_TOKEN --repo "$GITHUB_REPO"
kubectl -n "$NAMESPACE" delete secret lab4-deployer-token
```

Затем, **только если приложение и данные больше не нужны**, удали релизы и namespace. Удаление namespace удалит и PVC; при стандартной политике `yc-network-hdd` это приводит к удалению соответствующего диска и данных:

```bash
helm uninstall gateway payment rental cars --namespace "$NAMESPACE"
helm uninstall traefik --namespace ingress-system
kubectl delete namespace "$NAMESPACE"
kubectl delete namespace ingress-system
```

В консоли Yandex Cloud проверь удаление NLB и диска PostgreSQL. Если облако создавалось исключительно для этой лабы, удали группу узлов и кластер, подставив ID **именно учебной** группы:

```bash
yc managed-kubernetes node-group list
yc managed-kubernetes node-group delete YOUR_LAB_NODE_GROUP_ID
yc managed-kubernetes cluster delete "$YC_CLUSTER_ID"
```

Отдельно проверь оставшиеся диски, зарезервированные публичные IP, NAT-шлюз и другие ресурсы, созданные для лабы. Docker Hub token отзови в настройках Docker Hub. После удаления кластера локальный kubeconfig CI тоже больше не нужен; не публикуй его и резервную копию БД вместе с отчётом.
