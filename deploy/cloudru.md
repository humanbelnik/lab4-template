# Развёртывание v3 на Cloud.ru Evolution

Выполняйте команды в Bash из корня репозитория. Для ручной настройки нужны `kubectl`, Helm 3, `openssl`, `jq` и авторизованный GitHub CLI (`gh auth login`). Публикацию Docker-образов и установку приложения выполнит GitHub Actions после настройки доступа.

## 1. Создайте кластер

1. В личном кабинете **Cloud.ru Evolution** откройте **Контейнеры → Managed Kubernetes → Создать кластер**. Выберите Kubernetes 1.35, чтобы версия совпала с версией клиента в workflow. В разделе **Сеть** включите **Публичный IP-адрес** API, чтобы GitHub-hosted runner мог подключаться к кластеру. [Создание кластера](https://cloud.ru/docs/kubernetes-evolution/ug/topics/guides__cluster__create)
2. Добавьте группу из двух рабочих узлов `amd64`. Для учебной нагрузки выберите доступную конфигурацию от 1 vCPU и 2 ГБ на узел. Включите **CSI Driver** для диска PostgreSQL. Если кластер уже создан, установите драйвер в разделе **Плагины**. [Настройка плагинов](https://cloud.ru/docs/kubernetes-evolution/ug/topics/guides__addons__add)
3. В том же проекте настройте публичный **sNAT-шлюз** для исходящего доступа узлов к Docker Hub. Запишите UUID подсети рабочих узлов в разделе **Сеть → Подсети**. Он понадобится для балансировщика Traefik. [Подготовка сети для Managed Kubernetes](https://cloud.ru/docs/tutorials-evolution/list/topics/managed-kubernetes__deployment-app)
4. Установите `cloudlogin`, создайте персональный ключ Cloud.ru и скачайте kubeconfig для кластера. Сохраните его за пределами репозитория, настройте по инструкции провайдера и укажите путь в оболочке. [Подключение к кластеру](https://cloud.ru/docs/kubernetes-evolution/ug/topics/faq__cluster__kubeconfig)

```bash
export KUBECONFIG=/path/to/cloudru-kubeconfig.yaml
kubectl get nodes
kubectl get storageclass cloudru-ssd
```

Продолжайте, когда рабочие узлы имеют статус `Ready` и есть класс хранения `cloudru-ssd`. [Классы хранения Cloud.ru](https://cloud.ru/docs/kubernetes-evolution/ug/topics/guides__persistent-volumes__storage-class)

## 2. Установите Ingress Controller

Укажите UUID подсети рабочих узлов. Публичный балансировщик Cloud.ru обслуживает Traefik. В приложении внешний маршрут описан ресурсом Ingress для Gateway.

```bash
SUBNET_ID='UUID подсети рабочих узлов'
helm repo add traefik https://traefik.github.io/charts
helm repo update traefik
helm upgrade --install traefik traefik/traefik \
  --version 42.4.2 --namespace ingress --create-namespace \
  -f deploy/traefik-values.yaml \
  --set-string 'service.annotations.networking\.cloud\.ru/load-balancer-return-subnet-ids'="$SUBNET_ID" \
  --wait --timeout 10m

kubectl get ingressclass traefik
kubectl -n ingress get service traefik
```

Дождитесь `EXTERNAL-IP` у сервиса `traefik` и запишите `http://<EXTERNAL-IP>`. Этот адрес используется в `BASE_URL`. У Ingress без указанного хоста маршруты работают по IP. [Аннотации внешнего балансировщика Cloud.ru](https://cloud.ru/docs/kubernetes-evolution/ug/topics/guides__networks__load-balancer-external), [установка Helm-чарта Traefik](https://doc.traefik.io/traefik/getting-started/quick-start-with-kubernetes/)

## 3. Подготовьте namespace и PostgreSQL

```bash
kubectl create namespace test

for secret in postgres-admin cars-db rental-db payment-db; do
  kubectl -n test create secret generic "$secret" \
    --from-literal=password="$(openssl rand -hex 24)"
done

kubectl -n test apply -k deploy/postgres
kubectl -n test rollout status statefulset/postgres --timeout=5m
kubectl -n test get pvc
```

На чистом PVC PostgreSQL создаст базы `cars`, `rentals` и `payments` и роли с теми же именами. Сервисы сами создадут таблицы при старте, а Cars добавит тестовый автомобиль v3. При повторной установке с существующим PVC используйте прежние Secret. Пароли ролей сохраняются в PostgreSQL при первом запуске. [Инициализация официального образа PostgreSQL](https://hub.docker.com/_/postgres)

## 4. Настройте GitHub Actions

1. В Docker Hub создайте публичные репозитории `lab4-cars`, `lab4-rental`, `lab4-payment` и `lab4-gateway` под одним аккаунтом. Создайте персональный токен Docker Hub с правом записи. [Настройка публикации образов из GitHub Actions](https://docs.docker.com/build/ci/github-actions/)
2. В GitHub откройте **Settings → Secrets and variables → Actions**. В **Variables** добавьте `DOCKERHUB_USERNAME` (аккаунт Docker Hub) и `BASE_URL` (публичный URL Traefik из шага 2). В **Secrets** добавьте `DOCKERHUB_TOKEN`.
3. Создайте ServiceAccount и его права в namespace `test`. Укажите свой GitHub-репозиторий вместо `OWNER/REPO`. Команды соберут отдельный kubeconfig из адреса и сертификата API и токена ServiceAccount. [Токены ServiceAccount](https://kubernetes.io/docs/concepts/security/service-accounts/)

```bash
kubectl -n test apply -f deploy/ci-rbac.yaml
REPO='OWNER/REPO'
(
  set -euo pipefail
  umask 077
  ci_kubeconfig=$(mktemp)
  trap 'rm -f "$ci_kubeconfig"' EXIT
  ci_token=$(kubectl -n test create token lab4-deployer --duration=24h)
  kubectl config view --raw --minify --flatten -o json |
    jq --arg token "$ci_token" '{
      apiVersion: "v1",
      kind: "Config",
      clusters: [.clusters[0]],
      users: [{name: "lab4-deployer", user: {token: $token}}],
      contexts: [{name: "lab4", context: {
        cluster: .clusters[0].name, user: "lab4-deployer", namespace: "test"
      }}],
      "current-context": "lab4"
    }' > "$ci_kubeconfig"
  kubectl --kubeconfig "$ci_kubeconfig" auth can-i patch deployments --subresource=scale
  gh secret set KUBE_CONFIG --repo "$REPO" < "$ci_kubeconfig"
)
```

Перед повторным запуском после истечения токена выполните блок заново. Kubernetes может ограничить выданный срок до значения меньше запрошенного.

## 5. Опубликуйте код и проверьте результат

Убедитесь, что `origin` указывает на ваш GitHub-репозиторий, и отправьте изменения в `master`.

```bash
git remote get-url origin
git add .gitignore .github README.md report.md docker-compose.yml cars gateway rental payment charts deploy scripts/test-script.sh v3
git commit -m "Complete lab 4 variant v3"
git push origin master
```

Workflow **GitHub Classroom Workflow** запускается при push в `master`. Повторный запуск доступен в **Actions → GitHub Classroom Workflow → Run workflow** с выбором `master`.

Workflow соберёт и протестирует Go-сервисы, опубликует четыре образа с SHA коммита в качестве тега, установит четыре Helm-релиза в `test` и запустит Newman через внешний адрес. Результат автопроверки и баллы доступны в **Actions → Summary**. GitHub отключил сайт и API Classroom 28 августа 2026 года, поэтому этот результат нужно показать преподавателю в GitHub Actions. [Объявление GitHub](https://github.blog/changelog/2026-08-27-github-classroom-deprecated/)

```bash
kubectl -n test get deployment,service,ingress,pod,pvc
helm list -n test
BASE_URL='http://<EXTERNAL-IP>'
curl -fsS "$BASE_URL/manage/health"
curl -fsS "$BASE_URL/api/v1/cars?page=1&size=10"
```

Для самостоятельного прогона после завершения workflow установите Newman (`npm install --global newman@6.2.2`). Скрипт дважды масштабирует `payment` до нуля и возвращает исходное число реплик. Запускайте его отдельно от workflow, чтобы сценарии не меняли одни и те же данные одновременно.

```bash
BASE_URL="$BASE_URL" ./scripts/test-script.sh v3 payment test
```
