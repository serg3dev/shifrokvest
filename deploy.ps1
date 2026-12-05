[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Token,
  [string]$Repo = 'shifrokvest',
  [string]$GitUser = 'Deploy',
  [string]$GitEmail = 'deploy@example.com',
  [string]$SiteDir = $PSScriptRoot
)

$ErrorActionPreference = 'Stop'
$api = 'https://api.github.com'
$headers = @{
  Authorization = "Bearer $Token"
  Accept        = 'application/vnd.github+json'
  'User-Agent'  = 'multitool-deploy'
}

if (-not (Test-Path (Join-Path $SiteDir 'index.html'))) {
  throw "index.html не найден в $SiteDir"
}

$me = Invoke-RestMethod -Uri "$api/user" -Headers $headers -Method Get
$owner = $me.login
Write-Host "аккаунт: $owner"

try {
  $null = Invoke-RestMethod -Uri "$api/user/repos" -Method Post -Headers $headers `
    -ContentType 'application/json' `
    -Body (@{ name = $Repo; private = $false; has_issues = $false; has_wiki = $false } | ConvertTo-Json)
  Write-Host "репозиторий создан: $owner/$Repo"
}
catch {
  $code = $_.Exception.Response.StatusCode.value__
  if ($code -eq 422) { Write-Host "репозиторий уже есть: $owner/$Repo" }
  else { throw }
}

$prevEA = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
Push-Location $SiteDir
try {
  if (-not (Test-Path (Join-Path $SiteDir '.git'))) { git init | Out-Null }
  git add -A
  $dirty = git status --porcelain
  $hasHead = $false
  git rev-parse --verify HEAD *> $null
  if ($LASTEXITCODE -eq 0) { $hasHead = $true }
  if ($dirty -or -not $hasHead) {
    if (-not $hasHead) {
      git -c "user.name=$GitUser" -c "user.email=$GitEmail" commit --allow-empty -m "site" *> $null
    }
    else {
      git -c "user.name=$GitUser" -c "user.email=$GitEmail" commit -m "site" *> $null
    }
    Write-Host "коммит создан"
  }
  git branch -M main *> $null
  git remote remove origin *> $null
  git remote add origin "https://$Token@github.com/$owner/$Repo.git"
  git push -u origin main --porcelain 2>&1 | Out-Host
  $pushCode = $LASTEXITCODE
  git remote set-url origin "https://github.com/$owner/$Repo.git"
}
finally {
  Pop-Location
  $ErrorActionPreference = $prevEA
}
if ($pushCode -ne 0) { throw "git push завершился с кодом $pushCode" }
Write-Host "файлы отправлены"

try {
  $pages = Invoke-RestMethod -Uri "$api/repos/$owner/$Repo/pages" -Method Post -Headers $headers `
    -ContentType 'application/json' -Body '{"source":{"branch":"main","path":"/"}}'
}
catch {
  $code = $_.Exception.Response.StatusCode.value__
  if ($code -eq 409) { $pages = Invoke-RestMethod -Uri "$api/repos/$owner/$Repo/pages" -Headers $headers }
  else { throw }
}

$url = $pages.html_url
Write-Host "Pages: $url"

for ($i = 0; $i -lt 20; $i++) {
  Start-Sleep -Seconds 8
  try {
    $build = Invoke-RestMethod -Uri "$api/repos/$owner/$Repo/pages/builds/latest" -Headers $headers
    if ($build.status -eq 'built') { Write-Host 'сборка готова'; break }
    Write-Host "сборка: $($build.status)"
  }
  catch { Write-Host 'статус сборки пока недоступен' }
}

try {
  $probe = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 25
  $hasTitle = $probe.Content -match '<title>'
  Write-Host "проверка: HTTP $($probe.StatusCode), title найден: $hasTitle"
}
catch {
  Write-Host "проверка не прошла: $($_.Exception.Message)"
}

Write-Host ''
Write-Host "Готово: $url"
Write-Host 'Отзови токен: https://github.com/settings/tokens'

