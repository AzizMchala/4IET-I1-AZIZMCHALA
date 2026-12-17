#!/usr/bin/env bash
# =====================================================================
#  setup-pipeline.sh  -  a lancer UNE fois dans la VM (utilisateur devops)
#
#  1. Etat des outils (Java, Maven, Git, Docker, Jenkins, SonarQube, Minikube)
#  2. jenkins dans le groupe docker
#  3. SonarQube : demarrage, projet, token, webhook vers Jenkins
#  4. Jenkins  : plugins (sonar, blueocean, prometheus...), serveur SonarQube,
#                credentials (sonar-token, dockerhub-creds), job Pipeline-SonarQube
#
#  Usage :  bash scripts/setup-pipeline.sh
#  Les secrets sont demandes au clavier, ils ne sont jamais ecrits dans le depot.
# =====================================================================
set -euo pipefail

SONAR_URL="${SONAR_URL:-http://localhost:9092}"
SONAR_PROJECT_KEY="AppGestionDesProjets-backend"
SONAR_PROJECT_NAME="AppGestionDesProjets - Backend"
JENKINS_HOME_DIR="/var/lib/jenkins"
JENKINS_WAR="/usr/share/java/jenkins.war"
JOB_NAME="Pipeline-SonarQube"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"

c() { printf '\n\033[1;36m== %s ==\033[0m\n' "$*"; }
ok() { printf '\033[32m[OK]\033[0m %s\n' "$*"; }
ko() { printf '\033[31m[!!]\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------------
c "1. Etat des outils"
for t in java mvn git docker kubectl minikube node npm; do
  if command -v "$t" >/dev/null 2>&1; then
    case $t in
      java) v=$(java -version 2>&1 | head -1);;
      mvn) v=$(mvn -v 2>/dev/null | head -1);;
      kubectl) v=$(kubectl version --client 2>/dev/null | head -1);;
      minikube) v=$(minikube version --short 2>/dev/null);;
      *) v=$($t --version 2>/dev/null | head -1);;
    esac
    ok "$t : $v"
  else
    ko "$t absent"
  fi
done
docker compose version >/dev/null 2>&1 && ok "docker compose : $(docker compose version --short)" || ko "docker compose absent"
systemctl is-active --quiet jenkins && ok "Jenkins (service) actif" || ko "Jenkins n'est pas un service actif"
echo; docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}' || true
echo; docker images --format '{{.Repository}}:{{.Tag}}' | sort | head -30 || true
command -v minikube >/dev/null && minikube status 2>/dev/null | head -6 || true

if ! systemctl is-active --quiet jenkins; then
  ko "Ce script configure un Jenkins installe en service (apt). Arret."
  exit 1
fi

# ---------------------------------------------------------------------
c "2. Jenkins dans le groupe docker"
if id -nG jenkins | grep -qw docker; then ok "deja fait"; else sudo usermod -aG docker jenkins && ok "ajoute"; fi

# ---------------------------------------------------------------------
c "3. SonarQube"
SONAR_CT=$(docker ps -a --format '{{.Names}} {{.Image}}' | awk '$2 ~ /sonarqube/ {print $1; exit}')
if [ -n "${SONAR_CT}" ]; then
  docker start "$SONAR_CT" >/dev/null && ok "conteneur $SONAR_CT demarre"
else
  ko "aucun conteneur SonarQube : creation (port 9092 -> 9000)"
  docker run -d --name sonarqube --restart unless-stopped -p 9092:9000 sonarqube:lts-community
  SONAR_CT=sonarqube
fi
printf 'Attente de SonarQube'
for i in $(seq 1 60); do
  s=$(curl -s "$SONAR_URL/api/system/status" | grep -o '"status":"[A-Z]*"' || true)
  [ "$s" = '"status":"UP"' ] && break; printf '.'; sleep 5
done; echo
curl -s "$SONAR_URL/api/system/status"; echo

read -rp  "Login admin SonarQube [admin] : " SQ_USER; SQ_USER=${SQ_USER:-admin}
read -rsp "Mot de passe SonarQube de $SQ_USER : " SQ_PASS; echo
curl -sf -u "$SQ_USER:$SQ_PASS" "$SONAR_URL/api/authentication/validate" | grep -q '"valid":true' \
  && ok "connexion SonarQube" || { ko "mot de passe SonarQube refuse"; exit 1; }

curl -s -u "$SQ_USER:$SQ_PASS" -X POST "$SONAR_URL/api/projects/create" \
  --data-urlencode "project=$SONAR_PROJECT_KEY" --data-urlencode "name=$SONAR_PROJECT_NAME" >/dev/null || true
ok "projet $SONAR_PROJECT_KEY"

SQ_TOKEN=$(curl -s -u "$SQ_USER:$SQ_PASS" -X POST "$SONAR_URL/api/user_tokens/generate" \
  --data-urlencode "name=jenkins-$(date +%Y%m%d%H%M%S)" | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
[ -n "$SQ_TOKEN" ] && ok "token SonarQube genere" || { ko "token non genere"; exit 1; }

# Jenkins vu depuis le conteneur SonarQube = passerelle du reseau docker
GW=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}' "$SONAR_CT" | awk '{print $1}')
GW=${GW:-172.17.0.1}
HOOK_URL="http://$GW:8080/sonarqube-webhook/"
if ! curl -s -u "$SQ_USER:$SQ_PASS" "$SONAR_URL/api/webhooks/list" | grep -q "sonarqube-webhook"; then
  curl -s -u "$SQ_USER:$SQ_PASS" -X POST "$SONAR_URL/api/webhooks/create" \
    --data-urlencode "name=Jenkins" --data-urlencode "url=$HOOK_URL" >/dev/null
fi
ok "webhook Quality Gate -> $HOOK_URL"

# ---------------------------------------------------------------------
c "4. Jenkins"
read -rp  "Utilisateur DockerHub : " DH_USER
read -rsp "Token (ou mot de passe) DockerHub : " DH_PASS; echo
read -rp  "URL de TON depot GitHub (classe_nomEtudiant) : " GIT_URL
read -rp  "Branche [main] : " GIT_BRANCH; GIT_BRANCH=${GIT_BRANCH:-main}
read -rp  "Prefixe image nomprenom-classe-nomprojet [azizmchala-classe-appgestiondesprojets] : " IMG
IMG=${IMG:-azizmchala-classe-appgestiondesprojets}
IMG=$(echo "$IMG" | tr 'A-Z_' 'a-z-')

# 4a. Plugins
c "4a. Plugins Jenkins"
PM=/tmp/jenkins-plugin-manager.jar
if [ ! -s "$PM" ]; then
  URL=$(curl -s https://api.github.com/repos/jenkinsci/plugin-installation-manager-tool/releases/latest \
        | grep -o 'https://[^"]*jenkins-plugin-manager-[0-9.]*\.jar' | head -1)
  curl -sL "$URL" -o "$PM"
fi
sudo java -jar "$PM" --war "$JENKINS_WAR" --plugin-download-directory "$JENKINS_HOME_DIR/plugins" \
  --plugins workflow-aggregator git sonar blueocean pipeline-stage-view timestamper \
            credentials-binding prometheus email-ext 2>&1 | tail -3
sudo chown -R jenkins:jenkins "$JENKINS_HOME_DIR/plugins"
ok "plugins installes"

# 4b. Serveur SonarQube dans Jenkins (Administrer Jenkins > System)
sudo tee "$JENKINS_HOME_DIR/hudson.plugins.sonar.SonarGlobalConfiguration.xml" >/dev/null <<XML
<?xml version='1.1' encoding='UTF-8'?>
<hudson.plugins.sonar.SonarGlobalConfiguration plugin="sonar">
  <installations>
    <hudson.plugins.sonar.SonarInstallation>
      <name>SonarQube</name>
      <serverUrl>$SONAR_URL</serverUrl>
      <credentialsId>sonar-token</credentialsId>
      <webhookSecretId></webhookSecretId>
      <mojoVersion></mojoVersion>
      <additionalProperties></additionalProperties>
      <additionalAnalysisProperties></additionalAnalysisProperties>
      <triggers>
        <skipScmCause>false</skipScmCause>
        <skipUpstreamCause>false</skipUpstreamCause>
        <envVar></envVar>
      </triggers>
    </hudson.plugins.sonar.SonarInstallation>
  </installations>
  <buildWrapperEnabled>true</buildWrapperEnabled>
  <dataMigrated>true</dataMigrated>
  <credentialsMigrated>true</credentialsMigrated>
</hudson.plugins.sonar.SonarGlobalConfiguration>
XML

# 4c. SonarQube Scanner (Administrer Jenkins > Tools)
sudo tee "$JENKINS_HOME_DIR/hudson.plugins.sonar.SonarRunnerInstallation.xml" >/dev/null <<'XML'
<?xml version='1.1' encoding='UTF-8'?>
<hudson.plugins.sonar.SonarRunnerInstallation_-DescriptorImpl plugin="sonar">
  <installations>
    <hudson.plugins.sonar.SonarRunnerInstallation>
      <name>SonarScanner</name>
      <properties>
        <hudson.tools.InstallSourceProperty>
          <installers>
            <hudson.plugins.sonar.SonarRunnerInstaller>
              <id>latest</id>
            </hudson.plugins.sonar.SonarRunnerInstaller>
          </installers>
        </hudson.tools.InstallSourceProperty>
      </properties>
    </hudson.plugins.sonar.SonarRunnerInstallation>
  </installations>
</hudson.plugins.sonar.SonarRunnerInstallation_-DescriptorImpl>
XML

# 4d. Credentials + job, via un script d'init execute au demarrage puis supprime
JENKINSFILE_ESC=$(sed -e 's/\\/\\\\/g' -e 's/\$/\\$/g' "$REPO_DIR/Jenkinsfile" \
  | sed -e "s#defaultValue: 'https://github.com/Alaa-Rami/DevOps-AppGestionDesProjets.git'#defaultValue: '$GIT_URL'#" \
        -e "s#name: 'GIT_BRANCH',     defaultValue: 'main'#name: 'GIT_BRANCH',     defaultValue: '$GIT_BRANCH'#" \
        -e "s#defaultValue: 'CHANGE_ME'#defaultValue: '$DH_USER'#" \
        -e "s#defaultValue: 'azizmchala-classe-appgestiondesprojets'#defaultValue: '$IMG'#")
sudo mkdir -p "$JENKINS_HOME_DIR/init.groovy.d"
sudo tee "$JENKINS_HOME_DIR/init.groovy.d/zz-devops-setup.groovy" >/dev/null <<GROOVY
import jenkins.model.Jenkins
import com.cloudbees.plugins.credentials.CredentialsScope
import com.cloudbees.plugins.credentials.SystemCredentialsProvider
import com.cloudbees.plugins.credentials.domains.Domain
import com.cloudbees.plugins.credentials.impl.UsernamePasswordCredentialsImpl
import org.jenkinsci.plugins.plaincredentials.impl.StringCredentialsImpl
import org.jenkinsci.plugins.workflow.job.WorkflowJob
import org.jenkinsci.plugins.workflow.cps.CpsFlowDefinition
import hudson.util.Secret

def store = SystemCredentialsProvider.getInstance().getStore()
def dom = Domain.global()
['sonar-token','dockerhub-creds'].each { id ->
  def old = store.getCredentials(dom).find { it.id == id }
  if (old) store.removeCredentials(dom, old)
}
store.addCredentials(dom, new StringCredentialsImpl(CredentialsScope.GLOBAL, 'sonar-token',
    'Token SonarQube', Secret.fromString('$SQ_TOKEN')))
store.addCredentials(dom, new UsernamePasswordCredentialsImpl(CredentialsScope.GLOBAL, 'dockerhub-creds',
    'DockerHub', '$DH_USER', '$DH_PASS'))

def j = Jenkins.get()
def job = j.getItem('$JOB_NAME') ?: j.createProject(WorkflowJob, '$JOB_NAME')
job.setDefinition(new CpsFlowDefinition("""$JENKINSFILE_ESC""", true))
job.save()
println '>>> devops-setup : credentials et job $JOB_NAME OK'
GROOVY
sudo chown -R jenkins:jenkins "$JENKINS_HOME_DIR"/init.groovy.d "$JENKINS_HOME_DIR"/hudson.plugins.sonar.*.xml

c "Redemarrage de Jenkins"
sudo systemctl restart jenkins
printf 'Attente de Jenkins'
for i in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/login || true)
  [ "$code" = "200" ] && break; printf '.'; sleep 5
done; echo
sleep 10
# le script d'init contient des secrets : on le supprime des qu'il a tourne
sudo rm -f "$JENKINS_HOME_DIR/init.groovy.d/zz-devops-setup.groovy"
if sudo journalctl -u jenkins --since "-5 min" --no-pager | grep -q "devops-setup : credentials et job"; then
  ok "credentials sonar-token / dockerhub-creds et job $JOB_NAME crees"
else
  ko "le script d'init n'a pas confirme : voir  sudo journalctl -u jenkins -n 200"
fi

c "Termine"
echo "Jenkins   : http://localhost:8080/job/$JOB_NAME/  -> 'Build with Parameters'"
echo "Blue Ocean: http://localhost:8080/blue"
echo "SonarQube : http://localhost:9092/dashboard?id=$SONAR_PROJECT_KEY"
echo "Apres un build reussi : frontend http://localhost:8088 , API http://localhost:8089/projet/all ,"
echo "                       Prometheus :9090 , Grafana :3000 (ajouter ces ports dans VirtualBox pour Windows)"
