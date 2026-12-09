# Compila la web app y la publica en GitHub Pages:
#   https://axelholguin327-ux.github.io/riego-huerta-app/webapp/
#
# Uso (PowerShell, desde C:\dev\riego-huerta-app\app):
#   powershell -ExecutionPolicy Bypass -File publicar_web.ps1
#
# Pide el correo y la contraseña del usuario VISITANTE de ThingsBoard.
# Si los dejas vacíos, la web se publica sin el botón "Entrar como visitante".
#
# IMPORTANTE: los datos del visitante quedan dentro de la página publicada
# (cualquiera podría encontrarlos). Por eso ese usuario debe tener solo el rol
# "Visitante feria" (ver app/README.md) y hay que DESACTIVARLO al terminar la
# feria: ThingsBoard -> Users -> usuario visitante -> Disable account.

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

# Pide el correo hasta que sea válido (evita que se cuele texto pegado por error).
do {
  $email = (Read-Host 'Correo del usuario visitante (Enter para omitir)').Trim()
  $ok = (-not $email) -or ($email -match '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
  if (-not $ok) { Write-Host "  '$email' no es un correo válido. Escribe solo el correo, por ejemplo iot27793+feria@gmail.com" -ForegroundColor Yellow }
} until ($ok)
if ($email) { Write-Host "  Usando el correo: $email" -ForegroundColor Green }
$defines = @()
if ($email) {
  $secure = Read-Host 'Contraseña del usuario visitante' -AsSecureString
  $pass = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
  $defines = @("--dart-define=VISITOR_EMAIL=$email", "--dart-define=VISITOR_PASSWORD=$pass")
}

Write-Host "`nCompilando la web (tarda unos minutos)..." -ForegroundColor Green
flutter build web --release --base-href /riego-huerta-app/webapp/ @defines
if ($LASTEXITCODE -ne 0) { throw 'La compilación falló' }

$dest = Join-Path $PSScriptRoot '..\webapp'
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Copy-Item 'build\web' $dest -Recurse
Write-Host "Web copiada a $dest" -ForegroundColor Green

$resp = Read-Host '¿Subir a GitHub ahora? (s/n)'
if ($resp -eq 's') {
  Set-Location (Join-Path $PSScriptRoot '..')
  git add webapp
  git commit -m 'webapp: publicar versión web para la feria'
  git push
  Write-Host "`nListo. En 1-2 minutos estará en:" -ForegroundColor Green
  Write-Host '  https://axelholguin327-ux.github.io/riego-huerta-app/webapp/'
  if ($email) { Write-Host '  Enlace del QR (entra directo como visitante): https://axelholguin327-ux.github.io/riego-huerta-app/webapp/?visitante' }
}
