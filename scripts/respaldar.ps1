# respaldar.ps1
# Sin tildes a proposito: Windows PowerShell 5.1 las muestra mal.
# Saca una copia completa de la base con pg_dump (formato custom, comprimido) en la
# carpeta respaldos/ con la fecha y la hora en el nombre. Borra las copias de mas de
# 7 dias.
#
# Credenciales: solo por variables de entorno (PGHOST, PGPORT, PGUSER, PGPASSWORD).
# La carpeta respaldos/ esta en .gitignore: una copia de la base nunca va al repositorio.
#
# Uso (desde la raiz del repositorio):
#   ./scripts/respaldar.ps1
#   ./scripts/respaldar.ps1 -BaseDatos parkya -Carpeta D:\respaldos-parkya

param(
    [string]$BaseDatos = "parkya",
    [string]$Carpeta = "",
    [int]$DiasRetencion = 7
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command pg_dump -ErrorAction SilentlyContinue)) {
    Write-Error "No se encontro pg_dump en el PATH. Agregue la carpeta bin de PostgreSQL al PATH."
}

$raiz = Split-Path -Parent $PSScriptRoot
if ($Carpeta -eq "") { $Carpeta = Join-Path $raiz "respaldos" }
New-Item -ItemType Directory -Force -Path $Carpeta | Out-Null

$fecha = Get-Date -Format "yyyy-MM-dd_HHmm"
$archivo = Join-Path $Carpeta "$BaseDatos`_$fecha.dump"

Write-Host "Respaldando '$BaseDatos' en $archivo ..." -ForegroundColor Cyan
& pg_dump -d $BaseDatos -F c -f $archivo
if ($LASTEXITCODE -ne 0) {
    Write-Host "ERROR: pg_dump fallo" -ForegroundColor Red
    exit $LASTEXITCODE
}

$tamano = [math]::Round((Get-Item $archivo).Length / 1MB, 2)
Write-Host "Listo: $archivo ($tamano MB)" -ForegroundColor Green

# Retencion: se borran las copias mas viejas que $DiasRetencion dias.
Get-ChildItem -Path $Carpeta -Filter "$BaseDatos`_*.dump" |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$DiasRetencion) } |
    ForEach-Object {
        Write-Host "  Borrando copia vieja: $($_.Name)"
        Remove-Item $_.FullName
    }
