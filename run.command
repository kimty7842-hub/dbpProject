#!/bin/bash
# 헌혈플러스 실행 스크립트 (맥): Gradle 이 없으면 내려받은 뒤 서버를 띄운다.
cd "$(dirname "$0")"
exec > >(tee "$PWD/run.log") 2>&1
export JAVA_HOME="$(/usr/libexec/java_home -v 17+ 2>/dev/null || /usr/libexec/java_home)"
echo "JAVA_HOME=$JAVA_HOME"
"$JAVA_HOME/bin/java" -version
mkdir -p .tools
if [ ! -x .tools/gradle-8.10/bin/gradle ]; then
  echo "== Gradle 8.10 내려받는 중 =="
  curl -fL -o .tools/gradle.zip https://services.gradle.org/distributions/gradle-8.10-bin.zip || { echo "GRADLE_DOWNLOAD_FAILED"; exit 1; }
  (cd .tools && unzip -q -o gradle.zip && rm gradle.zip)
fi
echo "== 서버 시작: 'Started BloodplusApplication' 이 보이면 http://localhost:8080 에 접속하세요 =="
.tools/gradle-8.10/bin/gradle --no-daemon bootRun
