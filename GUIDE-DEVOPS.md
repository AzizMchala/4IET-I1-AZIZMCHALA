# Guide : finir les ateliers 4, 5, 7 et 8 et le projet DevOps

Tout le code est prêt dans ce dossier et commité sur `main` (commit « CI/CD : Jenkinsfile… »).
Build Maven vérifié sur le PC : 7 tests OK, JaCoCo OK, jar généré. Build Angular de production OK.

## 1. Pousser le code sur TON dépôt GitHub (format `classe_nomEtudiant`)

Crée un dépôt vide sur github.com (ex. `5SIM1_AzizMchala`), puis sur Windows :

```powershell
cd C:\Users\azizm\devops-projet\DevOps-AppGestionDesProjets
git remote set-url origin https://github.com/<ton-compte>/<classe>_<nom>.git
git push -u origin main
```

## 2. Dans la VM (terminal déjà connecté en `devops@devops`)

```bash
git clone https://github.com/<ton-compte>/<classe>_<nom>.git projet && cd projet
bash scripts/setup-pipeline.sh
```

Le script affiche l'état de tous les outils, puis il fait seul :
- l'ajout de `jenkins` au groupe `docker` ;
- dans SonarQube : le démarrage du conteneur, le projet `AppGestionDesProjets-backend`, le token et le webhook Quality Gate vers Jenkins ;
- dans Jenkins : les plugins (SonarQube Scanner, Blue Ocean, Prometheus, Timestamper, Email…), le serveur « SonarQube », le scanner, les credentials `sonar-token` et `dockerhub-creds`, et le job **Pipeline-SonarQube**.

Il te demande seulement : le mot de passe admin SonarQube, ton compte et ton token DockerHub, l'URL de ton dépôt et le nom de l'image (`nomprenom-classe-nomprojet`, en minuscules : DockerHub refuse les majuscules).
Évite le caractère `'` dans ces valeurs.

## 3. Lancer le pipeline

Jenkins → **Pipeline-SonarQube** → *Build with Parameters* → *Build*.
Étapes : GIT → Build → Tests → SonarQube → Quality Gate → Package → Docker Build → Docker Push → Deploy Docker Compose (→ Deploy Kubernetes si `DEPLOY_K8S` est coché).

| Service | Adresse depuis Windows (ports VirtualBox déjà ajoutés) |
|---|---|
| Jenkins / Blue Ocean | http://localhost:8080/blue |
| SonarQube | http://localhost:9092 |
| Frontend Angular | http://localhost:8088 |
| API Spring | http://localhost:8089/projet/all |
| Prometheus | http://localhost:9090 |
| Grafana (admin/admin) | http://localhost:3000 (source Prometheus déjà branchée ; importer le dashboard **4701** « JVM Micrometer ») |

## 4. Atelier 7 et 8 : Kubernetes (Minikube)

```bash
minikube start --driver=docker --cpus=2 --memory=2048 --disk-size=20g
kubectl create namespace devops
kubectl apply -f k8s/mysql-deployment.yaml
sed "s#DOCKERHUB_USER/BACKEND_REPO:TAG#<user>/<image>-backend:latest#" k8s/spring-deployment.yaml | kubectl apply -f -
sed "s#DOCKERHUB_USER/FRONTEND_REPO:TAG#<user>/<image>-frontend:latest#" k8s/frontend-deployment.yaml | kubectl apply -f -
kubectl get pods,svc -n devops
```

Avec le driver docker, les NodePort sont sur l'IP de Minikube, pas sur la VM. Pour les ouvrir depuis Windows :

```bash
kubectl port-forward --address 0.0.0.0 -n devops svc/frontend-service 30080:80 &
kubectl port-forward --address 0.0.0.0 -n devops svc/backend 30081:8080 &
```
Ensuite : http://localhost:30080 et http://localhost:30081/projet/all

Captures demandées : `kubectl get pods -n devops` (frontend + mysql + 2 spring), `kubectl get svc -n devops`, le frontend dans le navigateur, `curl` sur le backend, `kubectl logs <pod-spring>`.

### Réponses aux questions de réflexion (Atelier 8)
- **ClusterIP pour MySQL** : la base ne doit être joignable que dans le cluster (par le backend). L'exposer en NodePort l'ouvrirait à l'extérieur sans raison.
- **PVC** : il réserve le stockage persistant ; les données survivent au redémarrage du pod. Si on supprime le PVC (et le PV), les données de la base sont perdues.
- **Adresse de MySQL** : le DNS interne de Kubernetes résout le nom du Service `mysql-service`, injecté par la ConfigMap (`SPRING_DATASOURCE_URL`).
- **base64 dans le Secret** : c'est un encodage, pas un chiffrement. Il permet de stocker des valeurs binaires et Kubernetes l'impose dans `data:`. La protection vient des droits RBAC et du chiffrement d'etcd.
- **ConfigMap ou Secret** : la ConfigMap contient de la configuration non sensible en clair ; le Secret contient les données sensibles (mots de passe, tokens), avec un accès restreint et sans affichage par défaut.

## Atelier 5, partie 5 : où lire les résultats

SonarQube → projet `AppGestionDesProjets-backend` → *Overview* : Quality Gate, Bugs (Reliability), Vulnerabilities (Security), Code Smells (Maintainability), Coverage, Duplications, Technical Debt.

Bonus : pour faire échouer le Quality Gate, ajoute une condition « Coverage < 90 % » à une copie du Quality Gate et assigne-la au projet. Le stage *Quality Gate* passe alors au rouge et le pipeline s'arrête avant *Package*.

## Ce qui a changé dans le code
- `backend/pom.xml` : JaCoCo, propriétés Sonar, H2 pour les tests (le pipeline n'a pas besoin de MySQL), Actuator et Prometheus.
- `frontend` : les appels API passent par `/api` (proxy nginx vers le backend), car le port 8080 de la VM est pris par Jenkins.
- Nouveaux fichiers : `Jenkinsfile`, `docker-compose.yml`, `backend/Dockerfile`, `frontend/Dockerfile`, `k8s/*.yaml`, `monitoring/*`, `scripts/setup-pipeline.sh`.
