# Projet DevOps : état et mode d'emploi

Dépôt : https://github.com/AzizMchala/4IET-I1-AZIZMCHALA (branche `main`)
VM : VirtualBox « devops » (Ubuntu 26.04), `ssh devops@127.0.0.1 -p 2222`

## Ce qui tourne

| Service | Depuis Windows | Remarque |
|---|---|---|
| Jenkins | http://localhost:8080 | job **Pipeline-SonarQube**, Blue Ocean : http://localhost:8080/blue |
| SonarQube | http://localhost:9092 | projet `devops-app-gestion-projets` |
| Frontend (Docker Compose) | http://localhost:4200 | nginx relaie `/api` vers le backend |
| Backend (Docker Compose) | http://localhost:8081/projet/all | Actuator : `/actuator/health`, `/actuator/prometheus` |
| Prometheus | http://localhost:9090 | cibles : spring-backend, jenkins, prometheus |
| Grafana | http://localhost:3000 (admin/admin) | dossier DevOps → « AppGestionDesProjets - Monitoring » |
| Frontend (Kubernetes) | http://localhost:30080 | via `kubectl port-forward` (voir plus bas) |
| Backend (Kubernetes) | http://localhost:30081/projet/all | |

## Pipeline Jenkins (Jenkinsfile du dépôt)

Étapes : GIT → Build → Tests → SonarQube → Quality Gate → Package → Docker Build → Docker Push (option) → Deploy Docker Compose → Deploy Kubernetes (option).

Configuration Jenkins déjà faite :
- plugins SonarQube Scanner, Blue Ocean, Prometheus metrics, Pipeline Stage View et Timestamper ; mise à jour de Git, Email Extension et des autres plugins signalés ;
- *Administrer Jenkins → System* : serveur **SonarQube** `http://localhost:9092`, credential `sonar-token`, case « Enable injection… » cochée ;
- *Administrer Jenkins → Tools* : **SonarScanner** (installation automatique) et **JDK21** (Temurin, installation automatique : la VM n'a qu'un JRE, sans `javac`).

Remarques :
- **Quality Gate sans webhook.** SonarQube 26 refuse les webhooks vers une adresse locale. Le stage interroge donc l'API de SonarQube jusqu'à la fin de l'analyse, puis `waitForQualityGate` lit le résultat.
- **Images Docker** au format `nomprenom-classe-nomprojet`, publiées sur DockerHub (compte `azizmch`) : https://hub.docker.com/r/azizmch/azizmchala-4iet-i1-appgestiondesprojets-backend et https://hub.docker.com/r/azizmch/azizmchala-4iet-i1-appgestiondesprojets-frontend (tags `5` et `latest`, poussés le 17/12/2026). DockerHub impose les minuscules.
- **Push depuis Jenkins** : crée dans Jenkins un credential « Username with password » d'id `dockerhub-creds` (login `azizmch` et un token DockerHub). Lance ensuite *Build with Parameters* avec `PUSH_DOCKERHUB` coché (`DOCKERHUB_USER` vaut `azizmch` par défaut).

## Atelier 5, partie 5 : résultats SonarQube (build n°4)
1. Quality Gate : **Passed**
2. Bugs : **0**
3. Vulnerabilities : **12** (note de sécurité D : les entités JPA sont utilisées directement en `@RequestBody`. Le correctif serait d'utiliser des DTO.)
4. Code Smells : **0**
5. Coverage : **10 %** (7 tests : 6 tests unitaires du service Entreprise et 1 test de démarrage du contexte)
6. Duplications : **0 %**
7. Dette technique : **0 min** (638 lignes de code)

Bonus : pour faire échouer le Quality Gate, copie « Sonar way » dans SonarQube, ajoute la condition « Coverage < 80 % » sur *Overall code*, puis assigne cette copie au projet. Le stage Quality Gate passe alors au rouge et Package n'est pas exécuté.

## Atelier 7 et 8 : Minikube

kubectl et minikube sont installés dans `~/.local/bin` (dans le PATH via `~/.bashrc`).

```bash
minikube start --driver=docker --cpus=2 --memory=2048 --disk-size=20g
kubectl get nodes
kubectl get pods -n kube-system        # etcd, kube-apiserver, scheduler, controller-manager, coredns
kubectl get pods,svc -n devops         # frontend + mysql + 2 spring, 3 services
kubectl logs -n devops deploy/spring
```

Déploiement (déjà fait ; images construites par Jenkins et chargées dans Minikube) :
```bash
B=azizmchala/azizmchala-4iet-i1-appgestiondesprojets-backend:4
F=azizmchala/azizmchala-4iet-i1-appgestiondesprojets-frontend:4
minikube image load $B && minikube image load $F
kubectl apply -f k8s/mysql-deployment.yaml
sed "s#DOCKERHUB_USER/BACKEND_REPO:TAG#$B#" k8s/spring-deployment.yaml | kubectl apply -f -
sed "s#DOCKERHUB_USER/FRONTEND_REPO:TAG#$F#" k8s/frontend-deployment.yaml | kubectl apply -f -
```

Accès depuis Windows (à relancer après un redémarrage de la VM) :
```bash
nohup kubectl port-forward --address 0.0.0.0 -n devops svc/frontend-service 30080:80 >/tmp/pf-front.log 2>&1 &
nohup kubectl port-forward --address 0.0.0.0 -n devops svc/backend 30081:8080 >/tmp/pf-back.log 2>&1 &
```

### Réponses aux questions de réflexion (atelier 8)
- **ClusterIP pour MySQL** : la base ne doit être joignable que dans le cluster (par le backend). L'exposer en NodePort l'ouvrirait à l'extérieur sans raison.
- **PVC** : il réserve le stockage persistant ; les données survivent au redémarrage du pod. Si on supprime le PVC (et le PV), les données de la base sont perdues.
- **Adresse de MySQL** : le DNS interne de Kubernetes résout le nom du Service `mysql-service`, fourni par la ConfigMap (`SPRING_DATASOURCE_URL`).
- **base64 dans le Secret** : c'est un encodage, pas un chiffrement. Kubernetes l'impose dans `data:`, ce qui permet aussi les valeurs binaires. La protection vient des droits RBAC et du chiffrement d'etcd.
- **ConfigMap ou Secret** : la ConfigMap contient de la configuration non sensible en clair ; le Secret contient les mots de passe et tokens, avec un accès restreint et sans affichage par défaut.

## À faire de ton côté
- **Horloge de la VM** : elle retarde de 6 jours et le service NTP est inactif. Lance `sudo timedatectl set-ntp true`. Sans ça, les téléchargements depuis `updates.jenkins.io` échouent (certificat « pas encore valide »).
- **Captures d'écran** : Blue Ocean (build vert), dashboard SonarQube, configuration SonarQube dans Jenkins, `kubectl get pods/svc -n devops`, frontend dans le navigateur, Grafana.
- **DockerHub** : images déjà publiées ; pour que le stage Docker Push de Jenkins le fasse lui-même, ajoute le credential `dockerhub-creds` (voir plus haut).
