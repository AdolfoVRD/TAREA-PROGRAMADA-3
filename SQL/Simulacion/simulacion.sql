USE CuentaAhorro;
SET XACT_ABORT ON;
SET NOCOUNT ON;


--CREATE MASTER KEY
--ENCRYPTION BY PASSWORD = 'Adminbd3tareabd3!';


--CREATE DATABASE SCOPED CREDENTIAL CredencialBlob
--WITH
--    IDENTITY = 'SHARED ACCESS SIGNATURE',
--    SECRET = 'sp=racwdli&st=2026-11-19T06:21:30Z&se=2026-11-29T14:36:30Z&spr=https&sv=2026-02-06&sr=c&sig=VxDV6h01lDaUNpBttx0R9IWpiUmkqJQcdp%2BkH7zhVu8%3D';


--CREATE EXTERNAL DATA SOURCE FuenteBlob
--WITH (
--    TYPE = BLOB_STORAGE,
--    LOCATION = 'https://tareabd3.blob.core.windows.net/tareabd3',
--    CREDENTIAL = CredencialBlob
--);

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

DECLARE @Movimientos TABLE
(
    IdMovimientoXml INT IDENTITY(1,1) PRIMARY KEY,
    Fecha DATE NOT NULL,
    NumeroCuenta VARCHAR(64) NOT NULL,
    NombreTipo VARCHAR(64) NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    Descripcion NVARCHAR(256)
);

INSERT INTO @Movimientos (Fecha, NumeroCuenta, NombreTipo, Monto, Descripcion)
SELECT
    F.N.value('@Fecha', 'DATE'),
    M.N.value('@CodigoCuenta', 'VARCHAR(64)'),
    LTRIM(RTRIM(M.N.value('@Tipo', 'VARCHAR(64)'))),
    M.N.value('@Monto', 'DECIMAL(12,2)'),
    M.N.value('@Descripcion', 'NVARCHAR(256)')
FROM @xml.nodes('/Operaciones/FechaOperacion') AS F(N)
CROSS APPLY F.N.nodes('Movimientos') AS M(N);

DECLARE @EstadosCierre TABLE
(
    Posicion INT IDENTITY(1,1) PRIMARY KEY,
    IdEstadoCuenta INT NOT NULL
);

DECLARE @CuentasDia TABLE
(
    Posicion INT IDENTITY(1,1) PRIMARY KEY,
    NumeroCuenta VARCHAR(64) NOT NULL
);

DECLARE @MovimientosCuenta dbo.TMovimientoDia;

DECLARE @Detener BIT = 0;
DECLARE @Codigo INT;
DECLARE @NumeroCuenta VARCHAR(64);
DECLARE @Posicion INT;
DECLARE @UltimaPosicion INT;
DECLARE @IdEstadoCuenta INT;

-- Comienza el proceso desde la fecha siguiente
WHILE @Fecha <= @FechaFin AND @Detener = 0
BEGIN
    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM dbo.FechaProcesada WHERE Fecha = @Fecha)
        BEGIN
            --- Se crean Personas, cuentas, beneficiarios, usuarios y permisos del día
            EXEC dbo.SpCargarEntidadesDia
                @xml, @Fecha, @Codigo OUTPUT;
            IF @Codigo <> 0 SET @Detener = 1;

            -- Se procesan los movimientos del día
            DELETE FROM @CuentasDia;

            INSERT INTO @CuentasDia (NumeroCuenta)
            SELECT NumeroCuenta
            FROM @Movimientos
            WHERE Fecha = @Fecha
            GROUP BY NumeroCuenta
            ORDER BY MIN(IdMovimientoXml);

            SET @UltimaPosicion = 0;

            -- Se procesan los movimientos del día en orden
            WHILE @Detener = 0
            BEGIN
                SET @Posicion = NULL;

                SELECT TOP 1
                    @Posicion = Posicion,
                    @NumeroCuenta = NumeroCuenta
                FROM @CuentasDia
                WHERE Posicion > @UltimaPosicion
                ORDER BY Posicion;

                IF @Posicion IS NULL BREAK;
                SET @UltimaPosicion = @Posicion;

                DELETE FROM @MovimientosCuenta;

                INSERT INTO @MovimientosCuenta (Orden, NombreTipo, Monto, Descripcion)
                SELECT IdMovimientoXml, NombreTipo, Monto, Descripcion
                FROM @Movimientos
                WHERE Fecha = @Fecha
                AND NumeroCuenta = @NumeroCuenta;

                EXEC dbo.SpProcesarMovimientosCuenta
                    @inNumeroCuenta = @NumeroCuenta,
                    @inFecha = @Fecha,
                    @inMovimientos = @MovimientosCuenta,
                    @outResultCode = @Codigo OUTPUT;

                IF @Codigo <> 0
                BEGIN
                    INSERT INTO dbo.ErrorLog (Mensaje, CodigoError)
                    VALUES (CONCAT(N'Movimientos de la cuenta ', @NumeroCuenta, N' no aplicados el ', CONVERT(NVARCHAR(10), @Fecha, 23)), @Codigo);
                    SET @Detener = 1;
                END
            END;

            --- Se cierran los estados de cuenta que tengan fecha de cierre igual a la fecha actual
            IF @Detener = 0
            BEGIN
                DELETE FROM @EstadosCierre;

                INSERT INTO @EstadosCierre (IdEstadoCuenta)
                SELECT IdEstadoCuenta
                FROM dbo.Estado_de_Cuenta
                WHERE FechaFin = @Fecha
                AND EstaAbierto = 1
                ORDER BY IdEstadoCuenta;

                SET @UltimaPosicion = 0;

                WHILE @Detener = 0
                BEGIN
                    SET @Posicion = NULL;

                    SELECT TOP 1
                        @Posicion = Posicion,
                        @IdEstadoCuenta = IdEstadoCuenta
                    FROM @EstadosCierre
                    WHERE Posicion > @UltimaPosicion
                    ORDER BY Posicion;

                    IF @Posicion IS NULL BREAK;
                    SET @UltimaPosicion = @Posicion;

                    EXEC dbo.SpCerrarEstadoCuenta
                        @inIdEstadoCuenta = @IdEstadoCuenta,
                        @outResultCode = @Codigo OUTPUT;

                    IF @Codigo <> 0
                    BEGIN
                        INSERT INTO dbo.ErrorLog (Mensaje, CodigoError)
                        VALUES (CONCAT(N'Estado de cuenta no cerrado el ', CONVERT(NVARCHAR(10), @Fecha, 23), N', id ', @IdEstadoCuenta), @Codigo);
                        SET @Detener = 1;
                    END
                END;
            END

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

        INSERT INTO dbo.ErrorLog (Mensaje, CodigoError, StackTrace)
        VALUES (ERROR_MESSAGE(), 50008, CONCAT(ERROR_PROCEDURE(), ' - ', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));

        BREAK;
    END CATCH
END;
GO
