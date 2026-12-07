USE CuentaAhorro;
GO
CREATE OR ALTER PROCEDURE dbo.SpCerrarEstadoCuenta
    @inIdEstadoCuenta INT,
    @outResultCode INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @outResultCode = 0;

    BEGIN TRY
        DECLARE @NumeroCuenta VARCHAR(64);
        DECLARE @FechaCreacion DATE;
        DECLARE @FechaFin DATE;
        DECLARE @Saldo DECIMAL(12,2);
        DECLARE @SaldoInicial DECIMAL(12,2);
        DECLARE @SaldoMinimo DECIMAL(12,2);
        DECLARE @CantATM INT;
        DECLARE @CantHumano INT;
        DECLARE @SaldoMinPermitido DECIMAL(12,2);
        DECLARE @Multa DECIMAL(12,2);
        DECLARE @CargoMensual DECIMAL(12,2);
        DECLARE @MaxHumano INT;
        DECLARE @MaxATM INT;
        DECLARE @ComisionHumano DECIMAL(12,2);
        DECLARE @ComisionATM DECIMAL(12,2);
        DECLARE @Tasa DECIMAL(5,2);

        SELECT @NumeroCuenta = estado.NumeroCuenta,
               @FechaCreacion = cuenta.FechaCreacion,
               @FechaFin = estado.fechafin,
               @Saldo = cuenta.Saldo,
               @SaldoInicial = estado.saldoinicial,
               @SaldoMinimo = estado.saldoMinimo,
               @CantATM = estado.cantOpATM,
               @CantHumano = estado.cantOpHumano,
               @SaldoMinPermitido = tipoCuenta.SaldoMinimo,
               @Multa = tipoCuenta.MultaSaldoMin,
               @CargoMensual = tipoCuenta.CargoMensual,
               @MaxHumano = tipoCuenta.NumRetirosHumano,
               @MaxATM = tipoCuenta.NumRetirosAutomatico,
               @ComisionHumano = tipoCuenta.ComisionHumano,
               @ComisionATM = tipoCuenta.ComisionAutomatico,
               @Tasa = tipoCuenta.TasaInteresAnual
        FROM #EstadosCuentaCierre estado
        JOIN #Cuentas cuenta ON cuenta.NumeroCuenta = estado.NumeroCuenta
        JOIN dbo.Tipo_Cuenta_Ahorros tipoCuenta ON tipoCuenta.Id = cuenta.TipoCuentaId
        WHERE estado.IdEstadoCuenta = @inIdEstadoCuenta AND estado.EstaAbierto = 1;

        IF @NumeroCuenta IS NULL
        BEGIN
            SET @outResultCode = 50006;
            RETURN;
        END

        DECLARE @HayMovimientos BIT = 0;
        IF EXISTS (SELECT 1 FROM dbo.Movimiento WHERE IdEstadoCuenta = @inIdEstadoCuenta)
           OR EXISTS (SELECT 1 FROM #Movimientos WHERE IdEstadoCuenta = @inIdEstadoCuenta)
            SET @HayMovimientos = 1;

        DECLARE @Candidatos TABLE
        (
            Secuencia INT PRIMARY KEY,
            Nombre VARCHAR(64) NOT NULL,
            Monto DECIMAL(12,2) NOT NULL,
            Descripcion NVARCHAR(256) NOT NULL
        );

        -- Intereses sobre el saldo mínimo, tasa anual dividida entre 12
        INSERT INTO @Candidatos (Secuencia, Nombre, Monto, Descripcion)
        VALUES (1, 'Intereses Mensuales', CAST(ROUND(@SaldoMinimo * @Tasa / 100.0 / 12.0, 2) AS DECIMAL(12,2)), N'Intereses mensuales');

        -- Exceso de operaciones en cajero automático
        INSERT INTO @Candidatos (Secuencia, Nombre, Monto, Descripcion)
        VALUES (2, 'Comision Exceso ATM', CASE WHEN @CantATM > @MaxATM THEN (@CantATM - @MaxATM) * @ComisionATM ELSE 0 END,
                N'Comisión por exceso de operaciones en cajero automático');

        -- Exceso de operaciones en humano
        INSERT INTO @Candidatos (Secuencia, Nombre, Monto, Descripcion)
        VALUES (3, 'Comision Exceso Ventana', CASE WHEN @CantHumano > @MaxHumano THEN (@CantHumano - @MaxHumano) * @ComisionHumano ELSE 0 END,
                N'Comisión por exceso de operaciones en humano');

        -- Multa si el saldo estuvo por debajo del mínimo permitido
        INSERT INTO @Candidatos (Secuencia, Nombre, Monto, Descripcion)
        VALUES (4, 'Multa Saldo Minimo', CASE WHEN @SaldoMinimo < @SaldoMinPermitido THEN @Multa ELSE 0 END,
                N'Multa por saldo mínimo');

        -- Cargo por servicio
        INSERT INTO @Candidatos (Secuencia, Nombre, Monto, Descripcion)
        VALUES (5, 'Cargo Servicio Mensual', @CargoMensual, N'Cargo por servicio mensual');

        DELETE FROM @Candidatos WHERE Monto <= 0;

        IF EXISTS (SELECT 1
                   FROM @Candidatos candidato
                   LEFT JOIN dbo.Tipos_Movimiento tipo ON tipo.Nombre = candidato.Nombre
                   WHERE tipo.Id IS NULL)
        BEGIN
            INSERT INTO dbo.ErrorLog (Mensaje, CodigoError)
            VALUES (CONCAT(N'No se pudo registrar el movimiento de cierre del estado de cuenta ', @inIdEstadoCuenta), 50001);
            SET @outResultCode = 50001;
            RETURN;
        END

        DECLARE @Cierre TABLE
        (
            Secuencia INT PRIMARY KEY,
            IdTipoMovimiento INT NOT NULL,
            Monto DECIMAL(12,2) NOT NULL,
            Descripcion NVARCHAR(256) NOT NULL,
            NuevoSaldo DECIMAL(12,2) NOT NULL
        );

        INSERT INTO @Cierre (Secuencia, IdTipoMovimiento, Monto, Descripcion, NuevoSaldo)
        SELECT candidato.Secuencia,
               tipo.Id,
               candidato.Monto,
               candidato.Descripcion,
               @Saldo + SUM(CASE WHEN tipo.Accion = 'Credito' THEN candidato.Monto ELSE -candidato.Monto END)
                        OVER (ORDER BY candidato.Secuencia ROWS UNBOUNDED PRECEDING)
        FROM @Candidatos candidato
        JOIN dbo.Tipos_Movimiento tipo ON tipo.Nombre = candidato.Nombre COLLATE DATABASE_DEFAULT;

        DECLARE @SaldoFinal DECIMAL(12,2) = ISNULL((SELECT TOP 1 cierre.NuevoSaldo FROM @Cierre cierre ORDER BY cierre.Secuencia DESC), @Saldo);
        DECLARE @SaldoMinimoFinal DECIMAL(12,2) = ISNULL(
            (SELECT CASE
                        WHEN @SaldoInicial = 0 AND @HayMovimientos = 0 THEN MIN(cierre.NuevoSaldo)
                        WHEN MIN(cierre.NuevoSaldo) < @SaldoMinimo THEN MIN(cierre.NuevoSaldo)
                        ELSE @SaldoMinimo
                    END
             FROM @Cierre cierre), @SaldoMinimo);

        -- Abre el siguiente
        DECLARE @NuevoInicio DATE = DATEADD(DAY, 1, @FechaFin);
        DECLARE @NuevoFin DATE = DATEADD(MONTH, DATEDIFF(MONTH, @FechaCreacion, @FechaFin) + 1, @FechaCreacion);

        INSERT INTO #Movimientos (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo)
        SELECT @NumeroCuenta, @inIdEstadoCuenta, cierre.IdTipoMovimiento, @FechaFin, cierre.Monto, cierre.Descripcion, cierre.NuevoSaldo
        FROM @Cierre cierre
        ORDER BY cierre.Secuencia;

        -- Cierra el estado actual
        UPDATE #EstadosCuentaCierre
        SET saldo_final = @SaldoFinal,
            saldoMinimo = @SaldoMinimoFinal,
            EstaAbierto = 0,
            SiguienteInicio = @NuevoInicio,
            SiguienteFin = @NuevoFin
        WHERE IdEstadoCuenta = @inIdEstadoCuenta;

        UPDATE #Cuentas
        SET Saldo = @SaldoFinal
        WHERE NumeroCuenta = @NumeroCuenta;
    END TRY
    BEGIN CATCH
        PRINT CONCAT('Error al cerrar estado de cuenta: ', @NumeroCuenta, '. Error: ', ERROR_MESSAGE());
        INSERT INTO dbo.ErrorLog (Fecha, Mensaje, CodigoError, StackTrace)
        VALUES (
            GETDATE(),
            CONCAT('Error al cerrar estado de cuenta: ', @NumeroCuenta, '. ', ERROR_MESSAGE()),
            50008,
            CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE())
        );
        SET @outResultCode = 50008;
    END CATCH;
END
GO
