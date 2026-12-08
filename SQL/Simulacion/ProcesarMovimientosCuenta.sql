USE CuentaAhorro;
GO

CREATE OR ALTER PROCEDURE dbo.SpProcesarMovimientosCuenta
    @inMovimientoId INT,
    @outResultCode INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @outResultCode = 0;
    DECLARE @NumeroCuenta VARCHAR(64);
    DECLARE @IdEstadoCuenta INT;
    DECLARE @IdTipoMovimiento INT;
    DECLARE @Fecha DATE;
    DECLARE @Monto DECIMAL(12,2);
    DECLARE @Saldo DECIMAL(12,2);
    DECLARE @NuevoSaldo DECIMAL(12,2);
    DECLARE @MontoMaxSinpe DECIMAL(12,2);
    DECLARE @ComisionSinpe DECIMAL(12,2);
    DECLARE @ACCION VARCHAR(8);
    BEGIN TRY
        SELECT @NumeroCuenta = NumeroCuenta,
               @IdEstadoCuenta = IdEstadoCuenta,
               @IdTipoMovimiento = IdTipoMovimiento,
               @Fecha = Fecha,
               @Monto = Monto
        FROM #Movimientos
        WHERE Id = @inMovimientoId;

        IF @NumeroCuenta IS NULL
            THROW 50001, 'No se encontró el movimiento en #Movimientos.', 1;

        SELECT @ACCION = tipo.Accion
        FROM dbo.Tipos_Movimiento tipo
        WHERE tipo.Id = @IdTipoMovimiento;

        IF @ACCION IS NULL
            THROW 50002, 'No se encontró el tipo de movimiento en dbo.Tipos_Movimiento.', 1;

        IF NOT EXISTS (SELECT 1 FROM #Cuentas WHERE NumeroCuenta = @NumeroCuenta)
        BEGIN
            INSERT INTO #Cuentas (NumeroCuenta, TipoCuentaId, FechaCreacion, Saldo)
            SELECT
                cuenta.NumeroCuenta,
                cuenta.TipoCuentaId,
                cuenta.FechaCreacion,
                cuenta.Saldo
            FROM dbo.Cuenta cuenta
            WHERE cuenta.NumeroCuenta = @NumeroCuenta;
        END;
        
        SELECT @Saldo = cuenta.Saldo,
               @MontoMaxSinpe = tipoCuenta.MontoMaxSinpeDiario,
               @ComisionSinpe = tipoCuenta.ComisionSinpe
        FROM #Cuentas cuenta
        JOIN dbo.Tipo_Cuenta_Ahorros tipoCuenta ON tipoCuenta.Id = cuenta.TipoCuentaId
        WHERE cuenta.NumeroCuenta = @NumeroCuenta;

        IF @Saldo IS NULL
            THROW 50003, 'No se encontró el saldo de la cuenta en #Cuentas.', 1;

        IF @IdTipoMovimiento = 8 -- Movimiento de tipo SINPE
        BEGIN
            DECLARE @MontoTotalSinpe DECIMAL(12,2);
            SELECT @MontoTotalSinpe = SUM(Monto)
            FROM #Movimientos
            WHERE NumeroCuenta = @NumeroCuenta
              AND Fecha = @Fecha
              AND IdTipoMovimiento = 8;

            IF @MontoTotalSinpe > @MontoMaxSinpe
            BEGIN
                INSERT INTO #Movimientos
                    (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo, Aplicado)
                VALUES
                    (@NumeroCuenta, @IdEstadoCuenta, 10, @Fecha, @ComisionSinpe,
                     'Comisión por exceder monto máximo diario de SINPE', @Saldo, 0);
                    
            END
        END


        IF @ACCION = 'CREDITO'
        BEGIN
            SET @NuevoSaldo = @Saldo + @Monto;
            UPDATE #Cuentas
            SET Saldo = @NuevoSaldo
            WHERE NumeroCuenta = @NumeroCuenta;
            UPDATE #EstadosCuentaCierre
            SET saldo_final = @NuevoSaldo
            WHERE IdEstadoCuenta = @IdEstadoCuenta;
            UPDATE #Movimientos
            SET NuevoSaldo = @NuevoSaldo,
                Aplicado = 1
            WHERE Id = @inMovimientoId;
        END
        ELSE IF @ACCION = 'DEBITO'
        BEGIN
            SET @NuevoSaldo = @Saldo - @Monto;
            IF @NuevoSaldo < 0
            BEGIN
                UPDATE #Movimientos
                SET NuevoSaldo = @Saldo,
                    Aplicado = 0
                WHERE Id = @inMovimientoId;
                SET @outResultCode = 2; -- Código de error por saldo insuficiente
                RETURN;
            END
            UPDATE #Cuentas
            SET Saldo = @NuevoSaldo
            WHERE NumeroCuenta = @NumeroCuenta;
            UPDATE #EstadosCuentaCierre
            SET saldo_final = @NuevoSaldo
            WHERE IdEstadoCuenta = @IdEstadoCuenta;
            UPDATE #Movimientos
            SET NuevoSaldo = @NuevoSaldo,
                Aplicado = 1
            WHERE Id = @inMovimientoId;
        END
        


    END TRY
    BEGIN CATCH
        PRINT 'Error al aplicar los movimientos: ' + ERROR_MESSAGE();
        INSERT INTO dbo.ErrorLog (Mensaje, CodigoError, StackTrace)
        VALUES (ERROR_MESSAGE(), 50008, CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));
        SET @outResultCode = 50008;
    END CATCH;
END
GO

CREATE OR ALTER PROCEDURE dbo.SpAplicarMovimientoEstadoCuenta
-- Aplica los cambios de un movimiento a las tablas temporales
    @inNumeroCuenta VARCHAR(64),
    @IdEstadoCuenta INT,
    @inIdTipoMovimiento INT,
    @InFecha DATE,
    @inMonto DECIMAL(12,2),
    @inDescripcion NVARCHAR(256),
    @outAplicado BIT OUTPUT,
    @outMonto DECIMAL(12,2) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Accion VARCHAR(8);
    DECLARE @Saldo DECIMAL(12,2);
    DECLARE @NuevoSaldo DECIMAL(12,2);
    DECLARE @Codigo INT;

    SELECT @Accion = tipo.Accion
    FROM dbo.Tipos_Movimiento tipo
    WHERE tipo.Id = @inIdTipoMovimiento;

    SELECT @Saldo = cuenta.Saldo
    FROM #Cuentas cuenta
    WHERE cuenta.NumeroCuenta = @inNumeroCuenta;


    BEGIN TRY
        IF @Accion = 'CREDITO'
        BEGIN
            SET @NuevoSaldo = @Saldo + @inMonto;
            SET @Codigo = 1; -- Código de éxito para crédito
        END
        ELSE IF @Accion = 'DEBITO'
        BEGIN
            SET @NuevoSaldo = @Saldo - @inMonto;
            IF @NuevoSaldo < 0
            BEGIN
                SET @outAplicado = 0;
                SET @outMonto = 0;
                SET @Codigo = 2; -- Código de error por saldo insuficiente
                RETURN;
            END
            SET @Codigo = 1; -- Código de éxito para débito
        END

        INSERT INTO #Movimientos
            (NumeroCuenta, IdEstadoCuenta, IdTipoMovimiento, Fecha, Monto, Descripcion, NuevoSaldo, Aplicado)
        VALUES
            (@inNumeroCuenta, @IdEstadoCuenta, @inIdTipoMovimiento, @InFecha, @inMonto,
             @inDescripcion, @NuevoSaldo, 1);

        UPDATE #EstadosCuentaCierre
        SET saldo_final = @NuevoSaldo
        WHERE IdEstadoCuenta = @IdEstadoCuenta;

        UPDATE #Cuentas
        SET Saldo = @NuevoSaldo
        WHERE NumeroCuenta = @inNumeroCuenta;


        SET @outAplicado = 1;
        SET @outMonto = @inMonto;


    END TRY
    BEGIN CATCH
        PRINT 'Error al aplicar el movimiento: ' + ERROR_MESSAGE();
        SET @outAplicado = 0;
        INSERT INTO dbo.ErrorLog (Fecha, Mensaje, CodigoError, StackTrace)
        VALUES (GETDATE(), 'Error al aplicar el movimiento: ' + ERROR_MESSAGE(), 500003,
            CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE()));


    END CATCH;
    
END;