# probar_restauracion.ps1
# Sin tildes a proposito: Windows PowerShell 5.1 las muestra mal.
# Prueba que un respaldo SIRVE: lo restaura en una base nueva y vacia
# (parkya_restaurada) y compara cuantas filas tiene cada tabla contra la original.
# Un respaldo que nunca se restauro no es un respaldo.
#
# Uso (desde la raiz del repositorio):
#   ./scripts/probar_restauracion.ps1                         (usa la copia mas reciente)
#   ./scripts/probar_restauracion.ps1 -Archivo respaldos\parkya_2026-12-09_2300.dump
#
# Para guardar la evidencia en un archivo:
#   ./scripts/probar_restauracion.ps1 | Out-File -Encoding utf8 docs/evidencia-restauracion.txt

param(
    [string]$Archivo = "",
    [string]$BaseOriginal = "parkya",
    [string]$BaseRestaurada = "parkya_restaurada"
)

$ErrorActionPreference = "Stop"
$raiz = Split-Path -Parent $PSScriptRoot

if ($Archivo -eq "") {
    $ultimo = Get-ChildItem -Path (Join-Path $raiz "respaldos") -Filter "*.dump" |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($null -eq $ultimo) {
        Write-Error "No hay respaldos en respaldos/. Ejecute primero ./scripts/respaldar.ps1"
    }
    $Archivo = $ultimo.FullName
}

Write-Output "Prueba de restauracion - $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
Write-Output "Respaldo: $Archivo"
Write-Output ""

# 1. Base nueva y vacia.
& psql -X -q -d postgres -c "DROP DATABASE IF EXISTS $BaseRestaurada WITH (FORCE);"
& psql -X -q -d postgres -c "CREATE DATABASE $BaseRestaurada ENCODING 'UTF8' TEMPLATE template0;"
if ($LASTEXITCODE -ne 0) { Write-Error "No se pudo crear $BaseRestaurada" }

# 2. Restaurar el respaldo en ella.
& pg_restore -d $BaseRestaurada $Archivo
if ($LASTEXITCODE -ne 0) { Write-Error "pg_restore fallo" }
Write-Output "Restaurado en '$BaseRestaurada'."
Write-Output ""

# 3. Contar filas de cada tabla en las dos bases y comparar.
$conteo = @"
SELECT 'sede', count(*) FROM sede UNION ALL
SELECT 'espacio', count(*) FROM espacio UNION ALL
SELECT 'tarifa', count(*) FROM tarifa UNION ALL
SELECT 'empleado', count(*) FROM empleado UNION ALL
SELECT 'cliente', count(*) FROM cliente UNION ALL
SELECT 'vehiculo', count(*) FROM vehiculo UNION ALL
SELECT 'suscripcion', count(*) FROM suscripcion UNION ALL
SELECT 'sesion', count(*) FROM sesion UNION ALL
SELECT 'pago', count(*) FROM pago UNION ALL
SELECT 'incidencia', count(*) FROM incidencia UNION ALL
SELECT 'auditoria_pago', count(*) FROM auditoria_pago UNION ALL
SELECT 'suma de pagos', sum(monto) FROM pago
"@

$original   = & psql -X -A -t -F "|" -d $BaseOriginal   -c $conteo
$restaurada = & psql -X -A -t -F "|" -d $BaseRestaurada -c $conteo

$iguales = 0
Write-Output ("{0,-16} {1,14} {2,14}  {3}" -f "Tabla", "Original", "Restaurada", "")
for ($i = 0; $i -lt $original.Count; $i++) {
    $o = $original[$i].Split("|")
    $r = $restaurada[$i].Split("|")
    $estado = if ($o[1] -eq $r[1]) { "OK" } else { "DIFERENTE" }
    if ($estado -eq "OK") { $iguales++ }
    Write-Output ("{0,-16} {1,14} {2,14}  {3}" -f $o[0], $o[1], $r[1], $estado)
}

Write-Output ""
Write-Output "$iguales de $($original.Count) iguales."

# 4. Las funciones y triggers tambien vinieron en el respaldo.
$objetos = & psql -X -A -t -d $BaseRestaurada -c "SELECT (SELECT count(*) FROM pg_proc WHERE proname IN ('fn_tarifa_vigente','fn_calcular_cobro','sp_registrar_salida')) || ' funciones/procedimiento, ' || (SELECT count(*) FROM pg_trigger WHERE tgname IN ('tg_sesion_validar_entrada','tg_pago_auditoria')) || ' triggers';"
Write-Output "En la base restaurada: $objetos (esperado: 3 y 2)."
