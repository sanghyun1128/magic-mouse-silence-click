#!/bin/bash
# Run interactively on the certificate owner's Mac. Never pass passwords as arguments.
set +x
set -euo pipefail
repo=sanghyun1128/magic-mouse-silence-click
dir="${1:?인증서 백업 폴더 경로를 지정하세요}"
p12="$dir/DeveloperIDApplication.p12"
cert="$dir/DeveloperIDApplication.cer"
[[ -t 0 && -r "$p12" && -r "$cert" ]] || { echo '터미널에서 인증서 폴더를 확인하고 실행하세요.'; exit 1; }
gh repo view "$repo" --json nameWithOwner --jq .nameWithOwner
team=$(/usr/bin/openssl x509 -in "$cert" -inform DER -noout -subject -nameopt RFC2253 | sed -nE 's/.*OU=([A-Z0-9]{10}),.*/\1/p')
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || exit 1
IFS= read -rsp '인증서 백업(.p12) 암호 (입력 내용은 보이지 않습니다): ' pass; echo
[[ -n "$pass" ]] || exit 1
expected=$(/usr/bin/openssl x509 -in "$cert" -inform DER -noout -modulus)
actual=$(printf '%s\n' "$pass" | /usr/bin/openssl pkcs12 -in "$p12" -passin stdin -nocerts -nodes | /usr/bin/openssl rsa -noout -modulus)
[[ "$expected" == "$actual" ]] || { echo '개인 키와 인증서가 일치하지 않습니다.'; exit 1; }
echo '인증서와 개인 키가 일치합니다.'
echo '공증용 앱 암호는 account.apple.com → 로그인 및 보안 → 앱 암호에서 생성하세요.'
read -rp 'Apple 계정 이메일: ' account
echo "$repo GitHub Actions Secrets에 공용 서명 키(.p12), 백업 암호, Apple 계정, 팀 ID, 앱 전용 암호를 등록합니다."
echo '이 저장소의 워크플로가 다른 앱에도 사용할 수 있는 서명 권한을 갖게 됩니다.'
echo '입력한 암호는 화면에 표시되지 않습니다. Return을 누르면 등록됩니다. 취소는 Ctrl+C입니다.'
IFS= read -rsp 'Apple 공증용 앱 전용 암호 (xxxx-xxxx-xxxx-xxxx): ' app_pass; echo
[[ "$account" == *@* && "$app_pass" =~ ^[[:alnum:]]{4}(-[[:alnum:]]{4}){3}$ ]] || { echo '계정 이메일이나 앱 전용 암호 형식을 확인하세요.'; exit 1; }
set_secret() { gh secret set "$1" --repo "$repo"; }
printf %s "$team" | set_secret APPLE_TEAM_ID
printf %s "$account" | set_secret APPLE_ID
printf %s "$app_pass" | set_secret APPLE_APP_PASSWORD
printf %s "$pass" | set_secret P12_PASSWORD
base64 < "$p12" | tr -d '\n' | set_secret DEVELOPER_ID_P12_BASE64
echo '등록 완료'
