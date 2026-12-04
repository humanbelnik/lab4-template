# Лаба № 4 в Yandex Cloud — вариант v3

Для сдачи нужен один кластер **Yandex Managed Service for Kubernetes** в российском регионе. GitHub Actions сам соберёт четыре образа, установит сервисы через Helm и проверит отказ Payment. Для внешней проверки хватит IP-адреса Traefik. Домен покупать не требуется.

## 1. Проверьте, можно ли запустить лабу за 0 ₽

- **Если у кафедры есть учебное облако**, попросите доступ к выделенному для вас каталогу с оплаченными ресурсами и правами на создание кластера и управление Kubernetes. Это самый короткий путь без личной карты. Если преподаватель выдал промокод Yandex Cloud, при создании платёжного аккаунта выберите **У меня есть промокод** и проверьте сумму и срок в биллинге. [Программа для вузов](https://yandex.cloud/ru/for-education-and-science/for-students) · [Регистрация с промокодом](https://yandex.cloud/ru/docs/getting-started/individuals/registration)
- **Если регистрируетесь сами**, войдите через Яндекс ID, откройте **Биллинг → Создать аккаунт**, выберите **Физическое лицо → Россия** и привяжите карту российского банка **при создании первого платёжного аккаунта**. Новому клиенту, который ранее не покупал услуги Yandex Cloud и не активировал пробный период, положен стартовый грант **от 4 000 ₽ на 60 дней**. При проверке карты банк временно блокирует **11 ₽**. Провайдер проверяет аккаунт и не указывает гарантированный срок активации для физлица. [Вход в консоль](https://console.yandex.cloud/) · [Условия гранта](https://yandex.cloud/ru/docs/getting-started/usage-grant) · [Регистрация физлица](https://yandex.cloud/ru/docs/getting-started/individuals/registration)
- **До заказа ресурсов** откройте свой платёжный аккаунт, проверьте доступный грант, дату окончания и привязку именно вашего облака. В условиях регистрации Яндекс также указывает пополнение для доступа к платным ресурсам. Если кабинет требует внести деньги или грант ещё не появился, при бюджете 0 ₽ остановитесь здесь и используйте учебный каталог. На личном аккаунте расходы сверх гранта оплачивает владелец. [Статусы аккаунта](https://yandex.cloud/ru/docs/billing/concepts/billing-account-statuses) · [Цикл оплаты](https://yandex.cloud/ru/docs/billing/payment/billing-cycle-individual)

**Ориентир на 27 ноября 2026 года — около 70 ₽ из гранта за 4 часа.** Для конфигурации ниже базовый мастер стоит примерно 7,20 ₽/ч, две обычные ВМ Intel Ice Lake — вместе 7,60 ₽/ч. Два HDD по 64 ГБ и том PostgreSQL на 10 ГиБ, четыре публичных IPv4 и один сетевой балансировщик добавляют примерно 2,64 ₽/ч. Оценка предполагает небольшой тестовый трафик. [Тариф мастера](https://github.com/yandex-cloud/docs/blob/master/md-docs/managed-kubernetes/pricing.md) · [ВМ и диски](https://github.com/yandex-cloud/docs/blob/master/md-docs/compute/pricing.md) · [IPv4](https://github.com/yandex-cloud/docs/blob/master/md-docs/vpc/pricing.md) · [Балансировщик](https://github.com/yandex-cloud/docs/blob/master/md-docs/network-load-balancer/pricing.md)

Создавайте стенд в день проверки. При круглосуточной работе с таким расходом 4 000 ₽ уйдут примерно за 9–10 дней. Сверьте конфигурацию в калькуляторе с остатком гранта, особенно если выбрали другую платформу или включили резервные копии. Бюджет в биллинге присылает уведомления, ресурсы продолжают работать до удаления. [Калькулятор](https://yandex.cloud/ru/prices?state=195a9184658e#calculator) · [Уведомления](https://yandex.cloud/ru/docs/billing/concepts/budget)

## 2. Создайте кластер и откройте доступ для проверки

Создайте сеть, сервисный аккаунт, группу безопасности, базовый мастер и два рабочих узла по инструкции для веб-консоли. В ней указаны кнопки, значения каждого поля и признаки готовности. [Создание кластера в интерфейсе Yandex Cloud](yandex-cloud/cluster-console.md)

<details>
<summary>Создание группы безопасности одной командой в Cloud Shell</summary>

Если вы ещё не создали группу безопасности в интерфейсе, скопируйте идентификаторы каталога и сети и подставьте их ниже. Команда создаст группу `lab4-k8s` со всеми правилами из инструкции. [Правила для Kubernetes](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/security-groups)

```bash
yc config set folder-id 'ID_КАТАЛОГА'
yc vpc security-group create --name lab4-k8s --network-id 'ID_СЕТИ' \
  --rule 'direction=ingress,protocol=any,from-port=0,to-port=65535,predefined=self_security_group' \
  --rule 'direction=ingress,protocol=tcp,from-port=0,to-port=65535,predefined=loadbalancer_healthchecks' \
  --rule 'direction=ingress,protocol=icmp,v4-cidrs=[10.0.0.0/8,172.16.0.0/12,192.168.0.0/16]' \
  --rule 'direction=ingress,protocol=any,from-port=0,to-port=65535,v4-cidrs=[10.96.0.0/16,10.112.0.0/16]' \
  --rule 'direction=ingress,protocol=tcp,port=443,v4-cidrs=[0.0.0.0/0]' \
  --rule 'direction=ingress,protocol=tcp,port=6443,v4-cidrs=[0.0.0.0/0]' \
  --rule 'direction=ingress,protocol=tcp,port=30080,v4-cidrs=[0.0.0.0/0]' \
  --rule 'direction=egress,protocol=any,from-port=0,to-port=65535,v4-cidrs=[0.0.0.0/0]'
```

</details>

### Подключитесь к кластеру

Команды выполняйте в **Bash из корня этой рабочей копии**. Нужны `yc` (локально выполните `yc init`), `kubectl`, Helm 3, `jq` и `openssl`. Можно работать в браузерном **Cloud Shell** из консоли Yandex Cloud. Тогда сначала откройте там копию репозитория с текущими изменениями. [Установка YC CLI](https://yandex.cloud/ru/docs/cli/quickstart) · [Cloud Shell](https://yandex.cloud/ru/docs/console/quickstart/cloud-shell)

В карточке кластера откройте **Обзор**, скопируйте **Идентификатор** и подставьте его в команду ниже. Подключение сохранится отдельно от kubeconfig Cloud.ru. Продолжайте, когда оба узла имеют статус `Ready` и команда выводит класс `yc-network-hdd`. [Подключение к кластеру](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/)

```bash
mkdir -p "$HOME/.kube"
export KUBECONFIG="$HOME/.kube/lab4-yandex.yaml"
yc managed-kubernetes cluster get-credentials 'ID_КЛАСТЕРА_ИЗ_ОБЗОРА' --external --kubeconfig "$KUBECONFIG"
kubectl get nodes
kubectl get storageclass yc-network-hdd
```

## 3. Установите Traefik и PostgreSQL

На Yandex Cloud сервис Traefik типа `LoadBalancer` сам заказывает внешний сетевой балансировщик. Откройте только HTTP для этой лабы. Все четыре сервиса приложения используют `ClusterIP`, наружу ведёт один Ingress класса `traefik` для Gateway. [Балансировщик Yandex Cloud](https://yandex.cloud/ru/docs/managed-kubernetes/operations/create-load-balancer) · [Параметры чарта Traefik](https://raw.githubusercontent.com/traefik/traefik-helm-chart/v42.4.2/traefik/values.yaml)

```bash
helm upgrade --install traefik traefik --repo https://traefik.github.io/charts \
  --version 42.4.2 -n ingress --create-namespace \
  --set ingressClass.name=traefik --set ingressClass.isDefaultClass=false \
  --set providers.kubernetesCRD.enabled=false \
  --set providers.kubernetesGateway.enabled=false \
  --set ports.web.nodePort=30080 --set ports.websecure.expose.default=false \
  --wait --timeout 10m
kubectl get ingressclass traefik
kubectl -n ingress wait --for=jsonpath='{.status.loadBalancer.ingress[0].ip}' svc/traefik --timeout=5m
BASE_URL="http://$(kubectl -n ingress get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
printf '%s\n' "$BASE_URL"
curl --connect-timeout 5 -sS -o /dev/null -w '%{http_code}\n' "$BASE_URL/"
```

Сохраните выведенный URL для Actions. **До установки приложения ответ `404` ожидаем** и подтверждает, что HTTP дошёл до Traefik. Если внешний IP остаётся `<pending>`, посмотрите события в `kubectl -n ingress describe svc traefik` и проверьте квоты адресов и балансировщиков.

```bash
kubectl create namespace test --dry-run=client -o yaml | kubectl apply -f -
for secret in postgres-admin cars-db rental-db payment-db; do
  if [[ -z $(kubectl -n test get secret "$secret" --ignore-not-found -o name) ]]; then
    kubectl -n test create secret generic "$secret" --from-literal=password="$(openssl rand -hex 24)"
  fi
done
kubectl -n test apply -k deploy/yandex-cloud/postgres
kubectl -n test rollout status statefulset/postgres --timeout=5m
kubectl -n test get pvc data-postgres-0
kubectl -n test apply -f deploy/ci-rbac.yaml
```

У PVC должен быть статус `Bound` и класс `yc-network-hdd`. Манифест Yandex использует общий скрипт инициализации для баз `cars`, `rentals` и `payments`. При повторном запуске уже созданные пароли сохраняются. [Классы хранения Yandex Cloud](https://yandex.cloud/ru/docs/managed-kubernetes/operations/volumes/manage-storage-class)

## 4. Подключите GitHub Actions и сдайте работу

В своём репозитории откройте **Settings → Secrets and variables → Actions**. Если Docker Hub уже был настроен для Cloud.ru, достаточно заменить `BASE_URL` и `KUBE_CONFIG`.

| Где | Имя | Что указать |
| --- | --- | --- |
| Variables | `DOCKERHUB_USERNAME` | Логин владельца публичных репозиториев `lab4-cars`, `lab4-rental`, `lab4-payment`, `lab4-gateway`. Создайте их, если это первый запуск. |
| Secrets | `DOCKERHUB_TOKEN` | Персональный токен Docker Hub с правом записи. |
| Variables | `BASE_URL` | Выведенный выше `http://IP` балансировщика, без пути. |
| Secrets | `KUBE_CONFIG` | Полное содержимое файла из блока ниже. Runner подключается по токену с правами в namespace `test`. |

```bash
ci_config=$(mktemp)
(
  set -euo pipefail
  token=$(kubectl -n test create token lab4-deployer --duration=24h)
  kubectl config view --minify --flatten --raw -o json |
    jq --arg token "$token" '
      .users = [{name: "lab4-deployer", user: {token: $token}}]
      | .contexts[0].context += {user: "lab4-deployer", namespace: "test"}
    ' > "$ci_config"
  kubectl --kubeconfig "$ci_config" -n test auth can-i patch deployments --subresource=scale
  printf 'Файл для KUBE_CONFIG — %s\n' "$ci_config"
)
```

Ожидаемый ответ проверки прав — `yes`. Вставьте файл целиком как **Repository secret** через веб-интерфейс либо передайте его командой `gh secret set KUBE_CONFIG --repo OWNER/REPO < "$ci_config"`, если GitHub CLI уже авторизован. После сохранения удалите временный файл командой `rm -f -- "$ci_config"`. Перед показом в другой день выпустите токен заново и обновите секрет. Сервер может сократить запрошенный срок. [Доступ из CI без YC CLI](https://yandex.cloud/ru/docs/managed-kubernetes/operations/connect/create-static-conf) · [Токены ServiceAccount](https://kubernetes.io/docs/concepts/security/service-accounts/)

Отправьте версию лабы в ветку `master` своего репозитория. Если код уже там, откройте **Actions → GitHub Classroom Workflow → Run workflow → master**. Дождитесь зелёного задания **Publish, deploy and test v3**. В **Summary** успешный результат — **10/10**. Сохраните ссылку на этот запуск для преподавателя. [Workflow](../.github/workflows/classroom.yml) · [Сценарий автопроверки](../.github/classroom/autograding.json)

```bash
curl -fsS -o /dev/null -w '%{http_code}\n' "$BASE_URL/manage/health"
curl -fsS "$BASE_URL/api/v1/cars?page=1&size=10" | jq .
helm list -n test
kubectl -n test get deployment,service,ingress,pvc
```

На защите покажите HTTP `200`, тестовый Mercedes Benz, четыре Helm-релиза и Ingress `gateway`. В логе Actions видно, как тест останавливает и восстанавливает `payment`. Если нужен повторный прогон с ноутбука, дождитесь завершения CI и запустите `BASE_URL="$BASE_URL" ./scripts/test-script.sh v3 payment test` из корня репозитория с установленным Newman 6.2.2. [Скрипт проверки](../scripts/test-script.sh)

## 5. После сдачи прекратите расход гранта

Когда преподавателю уже не нужен живой стенд, вернитесь к kubeconfig лабы и проверьте имя контекста.

```bash
export KUBECONFIG="$HOME/.kube/lab4-yandex.yaml"
kubectl config current-context
```

В своём кластере для лабы удалите **приложение и данные PostgreSQL** из выделенного namespace. Выполните команды, пока кластер работает, чтобы контроллеры успели освободить диск и балансировщик. [Удаление постоянных томов](https://yandex.cloud/ru/docs/managed-kubernetes/concepts/volume) · [Удаление кластера](https://yandex.cloud/ru/docs/managed-kubernetes/operations/kubernetes-cluster/kubernetes-cluster-delete)

```bash
helm uninstall traefik -n ingress --wait
kubectl delete namespace test --wait=true
kubectl get pv
```

Дождитесь исчезновения тома с привязкой `test/data-postgres-0` и балансировщика Traefik. Затем в консоли удалите кластер лабы с группой узлов. Проверьте в каталоге **Compute Cloud → Виртуальные машины и Диски**, **Network Load Balancer** и **Virtual Private Cloud → IP-адреса**, что ресурсов лабы больше нет. Удалите оставшиеся от неё диски, статические адреса и, если создавались, снимки или резервные копии. В **Биллинг → Детализация** сверьте расходы с грантом. Простая остановка кластера оставляет диски, адреса и балансировщики в тарификации. [Что тарифицируется после остановки](https://yandex.cloud/ru/docs/managed-kubernetes/pricing)
