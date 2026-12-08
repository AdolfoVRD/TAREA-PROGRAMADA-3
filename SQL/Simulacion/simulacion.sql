USE CuentaAhorro;
SET XACT_ABORT ON;
SET NOCOUNT ON;

ALTER MASTER KEY
REGENERATE WITH ENCRYPTION BY PASSWORD = 'Adminbd3tareabd3!';


ALTER DATABASE SCOPED CREDENTIAL CredencialBlob
WITH IDENTITY = 'SHARED ACCESS SIGNATURE',
     SECRET = 'sp=r&st=2026-12-07T22:45:02Z&se=2026-12-16T07:00:02Z&spr=https&sv=2026-02-06&sr=c&sig=trx7xc%2Ft2SQxVzP30PH%2BWQLqisKQgiiaB9bUO9G0p2Y%3D';


ALTER EXTERNAL DATA SOURCE FuenteBlob
SET
    LOCATION = 'https://tareabd3.blob.core.windows.net/tareabd3',
   CREDENTIAL = CredencialBlob;

SELECT
    name,
    type_desc,
    location
FROM sys.external_data_sources
WHERE name = 'FuenteBlob';

DECLARE @xml XML;
SELECT @xml = CAST(BulkColumn AS XML)
FROM OPENROWSET(
    BULK 'OperacionesTarea3.xml',
    DATA_SOURCE = 'FuenteBlob',
    SINGLE_BLOB
) AS Archivo;

SELECT @xml AS XmlData;

-- Rango de fechas que trae el XML
DECLARE @Fecha DATE;
DECLARE @FechaFin DATE;
SELECT @Fecha = MIN(dia.value('@Fecha', 'DATE')),
       @FechaFin = MAX(dia.value('@Fecha', 'DATE'))
FROM @xml.nodes('/Operaciones/FechaOperacion') AS tablaDias(dia);
-- Tablas Temporales
-- Se crea una tabla temporal para almacenar los movimientos del día
CREATE TABLE #MovimientosDia
(
    IdMovimientoXml INT IDENTITY(1,1) PRIMARY KEY,
    Fecha DATE NOT NULL,
    NumeroCuenta VARCHAR(64)  NOT NULL,
    NombreTipo VARCHAR(64)  NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256) 
);
-- Se crea una tabla temporal para almacenar las cuentas que se cerrarán al final del día
CREATE TABLE #Cuentas
(
    NumeroCuenta VARCHAR(64)  NOT NULL PRIMARY KEY,
    TipoCuentaId INT NOT NULL,
    FechaCreacion DATE NOT NULL,
    Saldo DECIMAL(12,2) NOT NULL
);
CREATE TABLE #Movimientos
(
    Id INT IDENTITY(1,1) PRIMARY KEY,
    NumeroCuenta VARCHAR(64)  NOT NULL,
    IdEstadoCuenta INT NOT NULL,
    IdTipoMovimiento INT NOT NULL,
    Fecha DATE NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256) ,
    NuevoSaldo DECIMAL(12,2) NOT NULL,
    Aplicado BIT NOT NULL DEFAULT 0
);
-- Se crea una tabla temporal para almacenar los estados de cuenta que se cerrarán al final del día
CREATE TABLE #EstadosCuentaCierre
(
    IdEstadoCuenta INT NOT NULL PRIMARY KEY,
    NumeroCuenta VARCHAR(64) NOT NULL,
    fechaInicio DATE NOT NULL,
    fechafin DATE NOT NULL,
    saldoinicial DECIMAL(12,2) NOT NULL,
    saldoMinimo DECIMAL(12,2) NOT NULL,
    saldo_final DECIMAL(12,2) NOT NULL,
    cantOpATM INT NOT NULL DEFAULT 0,
    cantOpHumano INT NOT NULL DEFAULT 0,
    cantOpSinpe INT NOT NULL DEFAULT 0,
    EstaAbierto BIT NOT NULL DEFAULT 1,
    SiguienteInicio DATE NULL,
    SiguienteFin DATE NULL
);

-- Comienza el proceso desde la fecha siguiente
DECLARE @outResultado INT;
DECLARE @Detener BIT = 0;
DECLARE @Posicion INT;
DECLARE @UltimaPosicion INT;
DECLARE @IdEstadoCuenta INT;
DECLARE @IdMovimiento INT;
DECLARE @UltimoIdMovimiento INT;


WHILE @Fecha <= @FechaFin
BEGIN
    BEGIN TRY
        
            PRINT 'Procesando el día: ' + CAST(@Fecha AS NVARCHAR(10));
            --- Se crean Personas, cuentas, beneficiarios, usuarios y permisos del día
            EXEC dbo.SpCargarEntidadesDia
                @xml, @Fecha,
                @outResultado OUTPUT;

            PRINT 'Se está cargando los movimientos del día';
            TRUNCATE TABLE #MovimientosDia;
            INSERT INTO #MovimientosDia
            (
                Fecha,
                NumeroCuenta,
                NombreTipo,
                Monto,
                Descripcion
            )
            SELECT
                F.N.value('@Fecha', 'DATE'),
                M.N.value('@CodigoCuenta', 'VARCHAR(64)'),
                LTRIM(RTRIM(M.N.value('@Tipo', 'VARCHAR(64)'))),
                M.N.value('@Monto', 'DECIMAL(12,2)'),
                M.N.value('@Descripcion', 'NVARCHAR(256)')
            FROM @xml.nodes('/Operaciones/FechaOperacion') AS F(N)
            CROSS APPLY F.N.nodes('Movimientos') AS M(N)
            WHERE F.N.value('@Fecha', 'DATE') = @Fecha;

             PRINT 'Se esta cargando las cuentas del día';

            INSERT INTO #Cuentas (NumeroCuenta, TipoCuentaId, FechaCreacion, Saldo)
            SELECT cuenta.NumeroCuenta, cuenta.TipoCuentaId, cuenta.FechaCreacion, cuenta.Saldo
            FROM dbo.Cuenta cuenta
            -- Primero agregamos a la tabla temporal las cuentas que se tienen que actualizar ese dia
            WHERE EXISTS
            (
                SELECT 1
                FROM #MovimientosDia movimiento
                WHERE movimiento.NumeroCuenta = cuenta.NumeroCuenta
            )
            AND NOT EXISTS
            (
                SELECT 1
                FROM #Cuentas temporal
                WHERE temporal.NumeroCuenta = cuenta.NumeroCuenta
            );
            
            -- Se seleccionan los estados de cuenta abiertos que deben cerrarse al final del día
            TRUNCATE TABLE #EstadosCuentaCierre;
            INSERT INTO #EstadosCuentaCierre (IdEstadoCuenta, NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo, saldo_final)
            SELECT estado.IdEstadoCuenta, estado.NumeroCuenta, estado.fechaInicio, estado.fechafin, estado.saldoinicial, estado.saldoMinimo, estado.saldo_final
            FROM dbo.Estado_de_Cuenta estado
            WHERE estado.EstaAbierto = 1 AND estado.fechafin = @Fecha;
            -- Se insertan las cuentas que no tienen un estado de cuenta abierto para actualizarlas al cerrarlo
            INSERT INTO #Cuentas (NumeroCuenta, TipoCuentaId, FechaCreacion, Saldo)
            SELECT cuenta.NumeroCuenta, cuenta.TipoCuentaId, cuenta.FechaCreacion, cuenta.Saldo
            FROM dbo.Cuenta cuenta
            JOIN #EstadosCuentaCierre estado ON estado.NumeroCuenta = cuenta.NumeroCuenta
            WHERE NOT EXISTS
            (
                SELECT 1
                FROM #Cuentas temporal
                WHERE temporal.NumeroCuenta = cuenta.NumeroCuenta
            );

            IF EXISTS
            (
                SELECT 1
                FROM #MovimientosDia movimiento
                WHERE NOT EXISTS
                (
                    SELECT 1
                    FROM dbo.Tipos_Movimiento tipo
                    WHERE tipo.Nombre = movimiento.NombreTipo
                )
            )
                THROW 50004, 'Hay movimientos con un tipo que no existe en dbo.Tipos_Movimiento.', 1;

            IF EXISTS
            (
                SELECT 1
                FROM #MovimientosDia movimiento
                WHERE NOT EXISTS
                (
                    SELECT 1
                    FROM dbo.Estado_de_Cuenta estado
                    WHERE estado.NumeroCuenta = movimiento.NumeroCuenta
                      AND estado.EstaAbierto = 1
                      AND movimiento.Fecha BETWEEN estado.fechaInicio AND estado.fechafin
                )
            )
                THROW 50005, 'Hay movimientos sin un estado de cuenta abierto para su fecha.', 1;

            INSERT INTO #Movimientos
                (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo)
            SELECT TOP (2147483647)
                movimiento.NumeroCuenta,
                estado.IdEstadoCuenta,
                tipo.Id,
                movimiento.Fecha,
                movimiento.Monto,
                movimiento.Descripcion,
                cuenta.Saldo
            FROM #MovimientosDia movimiento
            JOIN dbo.Tipos_Movimiento tipo ON tipo.Nombre = movimiento.NombreTipo
            JOIN dbo.Estado_de_Cuenta estado
                ON estado.NumeroCuenta = movimiento.NumeroCuenta
               AND estado.EstaAbierto = 1
               AND movimiento.Fecha BETWEEN estado.fechaInicio AND estado.fechafin
            JOIN #Cuentas cuenta ON cuenta.NumeroCuenta = movimiento.NumeroCuenta
            WHERE movimiento.Fecha = @Fecha
            ORDER BY movimiento.IdMovimientoXml;

            SELECT @IdMovimiento = MIN(Id),
                   @UltimoIdMovimiento = MAX(Id)
            FROM #Movimientos
            WHERE Fecha = @Fecha
              AND Aplicado = 0;

            WHILE @IdMovimiento IS NOT NULL AND @IdMovimiento <= @UltimoIdMovimiento
            BEGIN
                EXEC dbo.SpProcesarMovimientosCuenta
                    @inMovimientoId = @IdMovimiento,
                    @outResultCode = @outResultado OUTPUT;

                SELECT @IdMovimiento = MIN(Id)
                FROM #Movimientos
                WHERE Id > @IdMovimiento
                  AND Id <= @UltimoIdMovimiento;
            END;

           

            WHILE EXISTS
            (
                SELECT 1
                FROM #EstadosCuentaCierre
                WHERE EstaAbierto = 1
                  AND fechafin = @Fecha
            )
            BEGIN
                SELECT TOP (1) @IdEstadoCuenta = IdEstadoCuenta
                FROM #EstadosCuentaCierre
                WHERE EstaAbierto = 1
                  AND fechafin = @Fecha
                ORDER BY IdEstadoCuenta;

                EXEC dbo.SpCerrarEstadoCuenta
                    @inIdEstadoCuenta = @IdEstadoCuenta,
                    @outResultado = @outResultado OUTPUT;
            END;


            
            

            
                

            BEGIN TRANSACTION;
                    -- Se insertan las tablas temporales a las tablas reales
                    INSERT INTO dbo.Movimiento (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo)
                    SELECT NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo
                    FROM #Movimientos
                    WHERE Fecha = @Fecha
                    ORDER BY Id;
                    
                    -- Se actualizan los estados de cuenta abiertos a la tabla real
                    UPDATE estado
                    SET saldoMinimo = temporal.saldoMinimo,
                        saldo_final = temporal.saldo_final,
                        cantOpATM = temporal.cantOpATM,
                        cantOpHumano = temporal.cantOpHumano,
                        cantOpSinpe = temporal.cantOpSinpe,
                        EstaAbierto = temporal.EstaAbierto
                    FROM dbo.Estado_de_Cuenta estado
                    JOIN #EstadosCuentaCierre temporal ON temporal.IdEstadoCuenta = estado.IdEstadoCuenta;
                    
                    UPDATE cuenta
                    SET Saldo = temporal.Saldo
                    FROM dbo.Cuenta cuenta
                    JOIN #Cuentas temporal ON temporal.NumeroCuenta = cuenta.NumeroCuenta;

                    INSERT INTO dbo.Estado_de_Cuenta (NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo, saldo_final)
                    SELECT estado.NumeroCuenta, estado.SiguienteInicio, estado.SiguienteFin, cuenta.Saldo, cuenta.Saldo, cuenta.Saldo
                    FROM #EstadosCuentaCierre estado
                    JOIN #Cuentas cuenta ON cuenta.NumeroCuenta = estado.NumeroCuenta
                    WHERE estado.EstaAbierto = 0
                      AND estado.fechafin = @Fecha;
                    TRUNCATE TABLE #Cuentas;
                    TRUNCATE TABLE #EstadosCuentaCierre;
                    TRUNCATE TABLE #Movimientos;
            COMMIT TRANSACTION;
            

           


        -- Pasar al siguiente día
        PRINT 'Se ha procesado el día: ' + CAST(@Fecha AS NVARCHAR(10));
        SET @Fecha = DATEADD(DAY, 1, @Fecha);

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        PRINT 'Error al procesar el día: ' + CAST(@Fecha AS NVARCHAR(10)) + '. Error: ' + ERROR_MESSAGE();
        INSERT INTO dbo.ErrorLog (Fecha, Mensaje, CodigoError, StackTrace)
        VALUES (GETDATE(), CONCAT('Error al procesar el día: ', CONVERT(VARCHAR(10), @Fecha, 23), '. ', ERROR_MESSAGE()), 50008,
            CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));
        SELECT TOP (1) * FROM dbo.ErrorLog ORDER BY Fecha DESC;

        BREAK;
    END CATCH;
END;
DROP TABLE IF EXISTS #MovimientosDia;
DROP TABLE IF EXISTS #EstadosCuentaCierre;
DROP TABLE IF EXISTS #Cuentas;
DROP TABLE IF EXISTS #Movimientos;
DROP TABLE IF EXISTS #CuentasDia;
GO
