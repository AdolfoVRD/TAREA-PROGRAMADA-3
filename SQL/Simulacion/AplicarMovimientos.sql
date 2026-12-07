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
    FROM dbo.Cuenta cuenta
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

        -- Actualizar el saldo en la tabla temporal #MovimientosDia
        INSERT INTO #MovimientosDia (Fecha, NumeroCuenta, NombreTipo, Monto, Descripcion)
        SELECT @InFecha, @inNumeroCuenta, tipo.Nombre, @inMonto, @inDescripcion
        FROM dbo.Tipos_Movimiento tipo
        WHERE tipo.Id = @inIdTipoMovimiento;

        -- Actualizar el saldo en la tabla temporal #EstadosCuentaCierre
        SET IDENTITY_INSERT #EstadosCuentaCierre ON;
        UPDATE #EstadosCuentaCierre
        SET saldo_final = @NuevoSaldo
        WHERE IdEstadoCuenta = @IdEstadoCuenta;
        SET IDENTITY_INSERT #EstadosCuentaCierre OFF;
        -- Actualizar el saldo en la tabla temporal #Cuentas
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