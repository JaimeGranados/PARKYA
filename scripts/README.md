# Scripts

`reconstruir.ps1`: borra y crea la base `parkya`, ejecuta `migraciones/*.sql` en orden y luego `seeds/*.sql`. Se detiene en el primer error.

Las credenciales se toman de las variables de entorno de PostgreSQL (`PGHOST`, `PGUSER`, `PGPASSWORD`), nunca del código.

`probar_restricciones.sql`: intenta 16 operaciones inválidas (sesión con salida antes de la entrada, tarifas que se cruzan, pago sin sesión ni suscripción, cliente en los dos subtipos, etc.) y muestra `OK` por cada una que la base rechaza con la restricción esperada. Corre dentro de una transacción con `ROLLBACK`, así que no deja datos.

`probar_entrega3.sql`: 31 pruebas de la Entrega 3 (funciones, los dos procedimientos, triggers, transacción y roles). Muestra lo esperado y lo obtenido en cada una. También termina en `ROLLBACK`.

`transacciones.sql`: las tres transacciones que pide la rúbrica (una con `COMMIT`, una con `ROLLBACK` y una con `ROLLBACK TO SAVEPOINT`) y qué pasa si una sentencia falla sin savepoint. **Sí deja datos** (las transacciones 1 y 3): reconstruir la base antes de correrlo otra vez.

`demo_entrega3.sql`: guion para la sustentación en pgAdmin, bloque por bloque, incluida la demo de niveles de aislamiento con dos ventanas. **Sí cambia datos**: reconstruir la base antes y después.

`respaldar.ps1`: copia completa con `pg_dump` en `respaldos/` (fuera del repo); borra las de más de 7 días.

`probar_restauracion.ps1`: restaura la copia más reciente en una base vacía (`parkya_restaurada`) y compara las filas de cada tabla con la original.

```powershell
./scripts/reconstruir.ps1
psql -X -d parkya -f scripts/probar_restricciones.sql
psql -X -d parkya -f scripts/probar_entrega3.sql
psql -X -d parkya -f scripts/transacciones.sql
./scripts/respaldar.ps1
./scripts/probar_restauracion.ps1
```
