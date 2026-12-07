USE CuentaAhorro;
SET XACT_ABORT ON;
SET NOCOUNT ON;


--ALTER MASTER KEY
--REGENERATE WITH ENCRYPTION BY PASSWORD = 'Adminbd3tareabd3!';


--ALTER DATABASE SCOPED CREDENTIAL CredencialBlob
--WITH IDENTITY = 'SHARED ACCESS SIGNATURE',
--     SECRET = 'sp=r&st=2026-12-06T19:40:02Z&se=2026-12-07T03:55:02Z&spr=https&sv=2026-02-06&sr=c&sig=M%2BIjQV0jD5A51RUWnjMeUEXjCnDrtVUfhzpynJzgaEg%3D';


--ALTER EXTERNAL DATA SOURCE FuenteBlob
--SET
--    LOCATION = 'https://tareabd3.blob.core.windows.net/tareabd3',
--    CREDENTIAL = CredencialBlob;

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
    NumeroCuenta VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL,
    NombreTipo VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256) COLLATE DATABASE_DEFAULT
);
-- Se crea una tabla temporal para almacenar las cuentas que se cerrarán al final del día
CREATE TABLE #Cuentas
(
    NumeroCuenta VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL PRIMARY KEY,
    TipoCuentaId INT NOT NULL,
    FechaCreacion DATE NOT NULL,
    Saldo DECIMAL(12,2) NOT NULL
);
CREATE TABLE #Movimientos
(
    Secuencia INT IDENTITY(1,1) PRIMARY KEY,
    NumeroCuenta VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL,
    IdEstadoCuenta INT NOT NULL,
    IdTipoMovimiento INT NOT NULL,
    Fecha DATE NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256) COLLATE DATABASE_DEFAULT,
    NuevoSaldo DECIMAL(12,2) NOT NULL
);
-- Se crea una tabla temporal para almacenar los estados de cuenta que se cerrarán al final del día
CREATE TABLE #EstadosCuentaCierre
(
    IdEstadoCuenta INT NOT NULL PRIMARY KEY,
    NumeroCuenta VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL,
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
CREATE TABLE #CuentasDia
(
    Posicion INT IDENTITY(1,1) PRIMARY KEY,
    NumeroCuenta VARCHAR(64) COLLATE DATABASE_DEFAULT NOT NULL
);

-- Comienza el proceso desde la fecha siguiente
DECLARE @outResultado INT;
DECLARE @Detener BIT = 0;
DECLARE @NumeroCuenta VARCHAR(64);
DECLARE @Posicion INT;
DECLARE @UltimaPosicion INT;
DECLARE @IdEstadoCuenta INT;

WHILE @Fecha <= @FechaFin AND @Detener = 0
BEGIN
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM dbo.FechaProcesada WHERE Fecha = @Fecha)
        BEGIN
            PRINT 'Procesando el día: ' + CAST(@Fecha AS NVARCHAR(10));
            --- Se crean Personas, cuentas, beneficiarios, usuarios y permisos del día
            EXEC dbo.SpCargarEntidadesDia
                @xml, @Fecha,
                @outResultado OUTPUT;
            IF @outResultado <> 0 SET @Detener = 1;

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

            TRUNCATE TABLE #CuentasDia;
            INSERT INTO #CuentasDia (NumeroCuenta)
            SELECT actividad.NumeroCuenta
            FROM (SELECT NumeroCuenta FROM #MovimientosDia
                  UNION
                  SELECT NumeroCuenta FROM dbo.Estado_de_Cuenta WHERE fechafin = @Fecha AND EstaAbierto = 1) actividad
            LEFT JOIN dbo.Estado_de_Cuenta abierto
                ON abierto.NumeroCuenta = actividad.NumeroCuenta AND abierto.EstaAbierto = 1
            ORDER BY ISNULL(abierto.IdEstadoCuenta, 2147483647), actividad.NumeroCuenta;

            SET @UltimaPosicion = 0;

            WHILE @Detener = 0
            BEGIN
                SET @Posicion = NULL;

                SELECT TOP 1
                    @Posicion = Posicion,
                    @NumeroCuenta = NumeroCuenta
                FROM #CuentasDia
                WHERE Posicion > @UltimaPosicion
                ORDER BY Posicion;

                IF @Posicion IS NULL BREAK;
                SET @UltimaPosicion = @Posicion;

                IF EXISTS (SELECT 1 FROM dbo.Movimiento WHERE NumeroCuenta = @NumeroCuenta AND Fecha = @Fecha) CONTINUE;

                TRUNCATE TABLE #Cuentas;
                TRUNCATE TABLE #EstadosCuentaCierre;
                TRUNCATE TABLE #Movimientos;

                INSERT INTO #Cuentas (NumeroCuenta, TipoCuentaId, FechaCreacion, Saldo)
                SELECT NumeroCuenta, TipoCuentaId, FechaCreacion, Saldo
                FROM dbo.Cuenta
                WHERE NumeroCuenta = @NumeroCuenta;

                INSERT INTO #EstadosCuentaCierre (IdEstadoCuenta, NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo, saldo_final, cantOpATM, cantOpHumano, cantOpSinpe, EstaAbierto)
                SELECT
                    IdEstadoCuenta,
                    NumeroCuenta,
                    fechaInicio,
                    fechafin,
                    saldoinicial,
                    saldoMinimo,
                    saldo_final,
                    cantOpATM,
                    cantOpHumano,
                    cantOpSinpe,
                    EstaAbierto
                FROM dbo.Estado_de_Cuenta
                WHERE NumeroCuenta = @NumeroCuenta AND EstaAbierto = 1;

                EXEC dbo.SpProcesarMovimientosCuenta
                    @inNumeroCuenta = @NumeroCuenta,
                    @inFecha = @Fecha,
                    @outResultCode = @outResultado OUTPUT;

                --- Se cierran los estados de cuenta abiertos del día
                SET @IdEstadoCuenta = NULL;
                SELECT @IdEstadoCuenta = IdEstadoCuenta
                FROM #EstadosCuentaCierre
                WHERE fechafin = @Fecha AND EstaAbierto = 1;

                IF @outResultado = 0 AND @IdEstadoCuenta IS NOT NULL
                    EXEC dbo.SpCerrarEstadoCuenta
                        @inIdEstadoCuenta = @IdEstadoCuenta,
                        @outResultCode = @outResultado OUTPUT;

                IF @outResultado <> 0
                BEGIN
                    INSERT INTO dbo.ErrorLog (Mensaje, CodigoError)
                    VALUES (CONCAT(N'Cuenta ', @NumeroCuenta, N' no procesada el ', CONVERT(NVARCHAR(10), @Fecha, 23)), @outResultado);
                    SET @Detener = 1;
                    CONTINUE;
                END

                BEGIN TRANSACTION;
                    -- Se insertan las tablas temporales a las tablas reales
                    INSERT INTO dbo.Movimiento (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo)
                    SELECT NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo
                    FROM #Movimientos
                    ORDER BY Secuencia;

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
                    WHERE estado.EstaAbierto = 0;
                COMMIT TRANSACTION;
            END;

            IF @Detener = 0
            BEGIN
                INSERT INTO dbo.FechaProcesada (Fecha) VALUES (@Fecha);
                PRINT 'Se ha procesado el día: ' + CAST(@Fecha AS NVARCHAR(10));
            END
        END

        -- Pasar al siguiente día
        IF @Detener = 0 SET @Fecha = DATEADD(DAY, 1, @Fecha);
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
