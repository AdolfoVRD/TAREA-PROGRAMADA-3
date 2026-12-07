# TAREA PROGRAMADA 2
David Villavicencio y Sebastian Chinchilla Mata

## Orden de ejecución de los scripts SQL

1. `SQL/TABLAS/Tablas.sql`: tablas de catálogo y `ErrorLog`.
2. `SQL/TABLAS/InsercionTablas.sql`: carga de catálogos desde el XML.
3. `SQL/TABLAS/TablasNoCatalogo.sql`: tablas de clientes, cuentas, estados de cuenta, movimientos, bitácora y `FechaProcesada`.
4. `SQL/Triggers.sql`: trigger que abre el primer estado de cuenta.
5. `SQL/StoredProcidures/`: procedimientos de la aplicación (login, estados, beneficiarios, bitácora).
6. `SQL/Simulacion/`: `cargarEndidadesPorDia.sql`, `ProcesarMovimientosCuenta.sql`, `CerrarEstadoCuenta.sql` y por último `EliminarProcedimientosObsoletos.sql`.
7. `SQL/Simulacion/simulacion.sql`: ejecuta la simulación de todas las fechas del XML.

`SQL/Simulacion/borrarInsercion.sql` vacía los datos para volver a ejecutar la simulación desde cero.

`SpProcesarMovimientosCuenta` y `SpCerrarEstadoCuenta` calculan sobre las tablas temporales que crea `simulacion.sql`; la simulación escribe el resultado de cada cuenta en una sola transacción.

## Códigos de resultado

Los procedimientos de la simulación devuelven `@outResultCode`: 0 éxito; 50001 tipo de movimiento inexistente; 50002 monto inválido; 50003 cuenta inexistente; 50004 cuenta sin estado abierto; 50005 fondos insuficientes; 50006 estado de cuenta inexistente o ya cerrado; 50008 error de base de datos. Los rechazos y errores quedan en la tabla `ErrorLog`.
