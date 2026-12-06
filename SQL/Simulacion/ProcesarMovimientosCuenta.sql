USE CuentaAhorro;
GO
IF TYPE_ID('dbo.TMovimientoDia') IS NULL
    CREATE TYPE dbo.TMovimientoDia AS TABLE
    (
        Orden INT NOT NULL PRIMARY KEY,
        NombreTipo VARCHAR(64) NOT NULL,
        Monto DECIMAL(12,2) NOT NULL,
        Descripcion NVARCHAR(256) NULL
    );
GO

CREATE OR ALTER PROCEDURE dbo.SpProcesarMovimientosCuenta
    @inNumeroCuenta VARCHAR(64),
    @inFecha DATE,
    @inMovimientos dbo.TMovimientoDia READONLY,
    @outResultCode INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @outResultCode = 0;

    BEGIN TRY
        DECLARE @Saldo DECIMAL(12,2);
        DECLARE @MontoMaxSinpe DECIMAL(12,2);
        DECLARE @ComisionSinpe DECIMAL(12,2);
        DECLARE @IdEstadoCuenta INT;
        DECLARE @SaldoInicial DECIMAL(12,2);
        DECLARE @SaldoMinimo DECIMAL(12,2);
        DECLARE @CantATM INT;
        DECLARE @CantHumano INT;
        DECLARE @CantSinpe INT;
        DECLARE @HayMovimientos BIT = 0;
        DECLARE @TotalSinpe DECIMAL(12,2);
        DECLARE @IdTipoSinpe INT = (SELECT tipo.Id FROM dbo.Tipos_Movimiento tipo WHERE tipo.Nombre = 'Retiro Sinpe');
        DECLARE @IdComision INT = (SELECT tipo.Id FROM dbo.Tipos_Movimiento tipo WHERE tipo.Nombre = 'Comision Sinpe');
        DECLARE @AccionComision VARCHAR(8) = (SELECT tipo.Accion FROM dbo.Tipos_Movimiento tipo WHERE tipo.Nombre = 'Comision Sinpe');

        SELECT @Saldo = cuenta.Saldo,
               @MontoMaxSinpe = tipoCuenta.MontoMaxSinpeDiario,
               @ComisionSinpe = tipoCuenta.ComisionSinpe
        FROM dbo.Cuenta cuenta
        JOIN dbo.Tipo_Cuenta_Ahorros tipoCuenta ON tipoCuenta.Id = cuenta.TipoCuentaId
        WHERE cuenta.NumeroCuenta = @inNumeroCuenta;

        SELECT @IdEstadoCuenta = estado.IdEstadoCuenta,
               @SaldoInicial = estado.saldoinicial,
               @SaldoMinimo = estado.saldoMinimo,
               @CantATM = estado.cantOpATM,
               @CantHumano = estado.cantOpHumano,
               @CantSinpe = estado.cantOpSinpe
        FROM dbo.Estado_de_Cuenta estado
        WHERE estado.NumeroCuenta = @inNumeroCuenta AND estado.EstaAbierto = 1;

        IF EXISTS (SELECT 1 FROM dbo.Movimiento WHERE IdEstadoCuenta = @IdEstadoCuenta)
            SET @HayMovimientos = 1;

        SELECT @TotalSinpe = ISNULL(SUM(movimiento.Monto), 0)
        FROM dbo.Movimiento movimiento
        WHERE movimiento.NumeroCuenta = @inNumeroCuenta
          AND movimiento.Fecha = @inFecha
          AND movimiento.IdTipoMovimiento = @IdTipoSinpe;

        DECLARE @Resultado TABLE
        (
            Secuencia INT IDENTITY(1,1) PRIMARY KEY,
            IdTipoMovimiento INT NULL,
            NombreTipo VARCHAR(64) NOT NULL,
            Monto DECIMAL(12,2) NOT NULL,
            Descripcion NVARCHAR(256) NULL,
            NuevoSaldo DECIMAL(12,2) NULL,
            Codigo INT NOT NULL
        );

        DECLARE @Orden INT;
        DECLARE @UltimoOrden INT = 0;
        DECLARE @NombreTipo VARCHAR(64);
        DECLARE @Monto DECIMAL(12,2);
        DECLARE @Descripcion NVARCHAR(256);
        DECLARE @IdTipo INT;
        DECLARE @Accion VARCHAR(8);
        DECLARE @NombreCatalogo VARCHAR(64);
        DECLARE @NuevoSaldo DECIMAL(12,2);
        DECLARE @Codigo INT;
        DECLARE @CobraComision BIT;

        WHILE 1 = 1
        BEGIN
            SET @Orden = NULL;
            SET @IdTipo = NULL;
            SET @Accion = NULL;

            SELECT TOP 1
                @Orden = movimiento.Orden,
                @NombreTipo = movimiento.NombreTipo,
                @Monto = movimiento.Monto,
                @Descripcion = movimiento.Descripcion
            FROM @inMovimientos movimiento
            WHERE movimiento.Orden > @UltimoOrden
            ORDER BY movimiento.Orden;

            IF @Orden IS NULL BREAK;
            SET @UltimoOrden = @Orden;

            SELECT @IdTipo = tipo.Id, @Accion = tipo.Accion, @NombreCatalogo = tipo.Nombre
            FROM dbo.Tipos_Movimiento tipo
            WHERE tipo.Nombre = @NombreTipo;

            SET @Codigo = 0;
            SET @CobraComision = 0;

            IF @IdTipo IS NULL
                SET @Codigo = 50001;
            ELSE IF @Monto <= 0
                SET @Codigo = 50002;
            ELSE IF @Saldo IS NULL
                SET @Codigo = 50003;
            ELSE
            BEGIN
                SET @NuevoSaldo = CASE WHEN @Accion = 'Credito' THEN @Saldo + @Monto ELSE @Saldo - @Monto END;

                -- Un movimiento del cliente no puede dejar el saldo negativo
                IF @NuevoSaldo < 0
                    SET @Codigo = 50005;
                ELSE IF @IdEstadoCuenta IS NULL
                    SET @Codigo = 50004;
                ELSE IF @NombreTipo = 'Retiro Sinpe' AND @TotalSinpe + @Monto > @MontoMaxSinpe
                BEGIN
                    SET @CobraComision = 1;
                    IF @IdComision IS NULL
                        SET @Codigo = 50001;
                    ELSE IF @ComisionSinpe <= 0
                        SET @Codigo = 50002;
                END
            END

            IF @Codigo <> 0
            BEGIN
                INSERT INTO @Resultado (IdTipoMovimiento, NombreTipo, Monto, Descripcion, NuevoSaldo, Codigo)
                VALUES (@IdTipo, @NombreTipo, @Monto, @Descripcion, NULL, @Codigo);
                CONTINUE;
            END

            SET @Saldo = @NuevoSaldo;
            SET @SaldoMinimo = CASE
                -- Primer movimiento de un estado que empezó en cero
                WHEN @SaldoInicial = 0 AND @HayMovimientos = 0 THEN @NuevoSaldo
                WHEN @NuevoSaldo < @SaldoMinimo THEN @NuevoSaldo
                ELSE @SaldoMinimo
            END;
            SET @CantATM = @CantATM + CASE WHEN @NombreCatalogo = 'Retiro ATM' THEN 1 ELSE 0 END;
            SET @CantHumano = @CantHumano + CASE WHEN @NombreCatalogo = 'Retiro Ventana' THEN 1 ELSE 0 END;
            SET @CantSinpe = @CantSinpe + CASE WHEN @NombreCatalogo IN ('Deposito Sinpe', 'Retiro Sinpe') THEN 1 ELSE 0 END;
            SET @HayMovimientos = 1;

            INSERT INTO @Resultado (IdTipoMovimiento, NombreTipo, Monto, Descripcion, NuevoSaldo, Codigo)
            VALUES (@IdTipo, @NombreTipo, @Monto, @Descripcion, @NuevoSaldo, 0);

            IF @NombreTipo = 'Retiro Sinpe'
                SET @TotalSinpe = @TotalSinpe + @Monto;

            IF @CobraComision = 1
            BEGIN
                SET @NuevoSaldo = CASE WHEN @AccionComision = 'Credito' THEN @Saldo + @ComisionSinpe ELSE @Saldo - @ComisionSinpe END;
                SET @Saldo = @NuevoSaldo;
                SET @SaldoMinimo = CASE WHEN @NuevoSaldo < @SaldoMinimo THEN @NuevoSaldo ELSE @SaldoMinimo END;

                INSERT INTO @Resultado (IdTipoMovimiento, NombreTipo, Monto, Descripcion, NuevoSaldo, Codigo)
                VALUES (@IdComision, 'Comision Sinpe', @ComisionSinpe, N'Comisión por exceder el límite diario de Sinpe', @NuevoSaldo, 0);
            END
        END;

        IF EXISTS (SELECT 1 FROM @Resultado WHERE Codigo = 0)
        BEGIN
            BEGIN TRANSACTION;

            INSERT INTO dbo.Movimiento (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo)
            SELECT @inNumeroCuenta, @IdEstadoCuenta, resultado.IdTipoMovimiento, @inFecha, resultado.Monto, resultado.Descripcion, resultado.NuevoSaldo
            FROM @Resultado resultado
            WHERE resultado.Codigo = 0
            ORDER BY resultado.Secuencia;

            UPDATE dbo.Estado_de_Cuenta
            SET saldo_final = @Saldo,
                saldoMinimo = @SaldoMinimo,
                cantOpATM = @CantATM,
                cantOpHumano = @CantHumano,
                cantOpSinpe = @CantSinpe
            WHERE IdEstadoCuenta = @IdEstadoCuenta;

            UPDATE dbo.Cuenta
            SET Saldo = @Saldo
            WHERE NumeroCuenta = @inNumeroCuenta;

            COMMIT;
        END

        INSERT INTO dbo.ErrorLog (Mensaje, CodigoError)
        SELECT CONCAT(N'Movimiento no aplicado el ', CONVERT(NVARCHAR(10), @inFecha, 23), N' en la cuenta ', @inNumeroCuenta, N': ', resultado.NombreTipo, N' por ', resultado.Monto),
               resultado.Codigo
        FROM @Resultado resultado
        WHERE resultado.Codigo <> 0
        ORDER BY resultado.Secuencia;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;

        INSERT INTO dbo.ErrorLog (Mensaje, CodigoError, StackTrace)
        VALUES (ERROR_MESSAGE(), 50008, CONCAT(ERROR_PROCEDURE(), ' - ', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));
        SET @outResultCode = 50008;
    END CATCH
END
GO
