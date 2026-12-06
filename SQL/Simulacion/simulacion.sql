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

-- Se crea una tabla temporal para almacenar los movimientos del día
CREATE TABLE #MovimientosDia
(
    IdMovimientoXml INT IDENTITY(1,1) PRIMARY KEY,
    Fecha DATE NOT NULL,
    NumeroCuenta VARCHAR(64) NOT NULL,
    NombreTipo VARCHAR(64) NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256)
);
CREATE TABLE #Movimientos 
(
    IdMovimientoXml INT IDENTITY(1,1) PRIMARY KEY,
    Fecha DATE NOT NULL,
    NumeroCuenta VARCHAR(64) NOT NULL,
    NombreTipo VARCHAR(64) NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256)
);
-- Se crea una tabla temporal para almacenar los estados de cuenta que se cerrarán al final del día
CREATE TABLE #EstadosCuentaCierre
(
    IdEstadoCuenta INT IDENTITY(1,1) PRIMARY KEY,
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
    

);
-- Comienza el proceso desde la fecha siguiente
DECLARE @outResultado INT;
WHILE @Fecha <= @FechaFin
BEGIN
    BEGIN TRY
        PRINT 'Procesando el día: ' + CAST(@Fecha AS NVARCHAR(10));
        --- Se crean Personas, cuentas, beneficiarios, usuarios y permisos del día
        EXEC dbo.SpCargarEntidadesDia
            @xml, @Fecha,
            @outResultado OUTPUT;

        DECLARE @IdEstadoCuenta INT;
        
        INSERT INTO dbo.#EstadosCuentaCierre (IdEstadoCuenta, NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo, saldo_final, cantOpATM, cantOpHumano, cantOpSinpe, EstaAbierto)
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
        WHERE FechaFin = @Fecha AND EstaAbierto = 1;
        --- Se cierran los estados de cuenta abiertos del día
        WHILE EXISTS (
            SELECT 1
            FROM dbo.#EstadosCuentaCierre
            WHERE EstaAbierto = 1
        )
        BEGIN
            SELECT TOP 1
                @IdEstadoCuenta = IdEstadoCuenta
            FROM dbo.#EstadosCuentaCierre
            WHERE EstaAbierto = 1
            ORDER BY IdEstadoCuenta;

            EXEC dbo.SpCerrarEstadoCuenta
                @inIdEstadoCuenta = @IdEstadoCuenta,
                @outResultCode = @outResultado OUTPUT;
        END;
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
        
    BEGIN TRANSACTION;
        -- Se insertan las tablas temporales a las tablas reales
        INSERT INTO dbo.Movimiento (Fecha, NumeroCuenta, Monto, Descripcion)
        SELECT Fecha, NumeroCuenta, Monto, Descripcion
        FROM #MovimientosDia;
        
    COMMIT TRANSACTION;
        PRINT 'Se ha procesado el día: ' + CAST(@Fecha AS NVARCHAR(10))
        -- Pasar al siguiente día
        SET @Fecha = DATEADD(DAY, 1, @Fecha);
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        PRINT 'Error al procesar el día: ' + CAST(@Fecha AS NVARCHAR(10)) + '. Se ha hecho rollback de la transacción.';
        DELETE FROM #MovimientosDia;
        DELETE FROM #EstadosCuentaCierre;
        INSERT INTO dbo.ErrorLog (Fecha, Mensaje, CodigoError, StackTrace)
        VALUES (GETDATE(), 'Error al procesar el día: ' + CAST(@Fecha AS NVARCHAR(10)), 500001,
            CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));
        
        BREAK;
    END CATCH;
END;
DELETE FROM #MovimientosDia;
DELETE FROM #EstadosCuentaCierre;
GO
SELECT * FROM dbo.ErrorLog ORDER BY Fecha DESC;

