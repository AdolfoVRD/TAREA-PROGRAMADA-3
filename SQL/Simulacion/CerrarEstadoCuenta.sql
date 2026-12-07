USE CuentaAhorro;
GO
CREATE OR ALTER PROCEDURE dbo.SpCerrarEstadoCuenta
    @inIdEstadoCuenta INT,
    @outResultado INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @NumeroCuenta VARCHAR(64);
    DECLARE @FechaCreacion DATE;
    DECLARE @FechaFin DATE;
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
    DECLARE @Saldo DECIMAL(12,2);
    DECLARE @SaldoInicial DECIMAL(12,2);
    DECLARE @SaldoActual DECIMAL(12,2);
    DECLARE @HayMovimientos BIT;

    
    IF OBJECT_ID('tempdb..#EstadosCuentaCierre') IS NULL
    BEGIN
        CREATE TABLE #EstadosCuentaCierre
        (
            IdEstadoCuenta INT NOT NULL,
            NumeroCuenta VARCHAR(64) NOT NULL,
            fechaInicio DATE NULL,
            fechafin DATE NOT NULL,
            saldoinicial DECIMAL(12,2) NULL,
            saldoMinimo DECIMAL(12,2) NOT NULL,
            saldo_final DECIMAL(12,2) NULL,
            cantOpATM INT NOT NULL,
            cantOpHumano INT NOT NULL,
            EstaAbierto BIT NOT NULL
        );
    END;

    SELECT @NumeroCuenta = estado.NumeroCuenta,
           @FechaCreacion = cuenta.FechaCreacion,
           @FechaFin = estado.fechafin,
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
           @Tasa = tipoCuenta.TasaInteresAnual,
           @Saldo = COALESCE(estado.saldo_final, estado.saldoinicial, 0),
           @SaldoInicial = ISNULL(estado.saldoinicial, 0),
           @HayMovimientos = CASE WHEN estado.saldo_final IS NULL THEN 0 ELSE 1 END
    FROM #EstadosCuentaCierre estado
    JOIN dbo.Cuenta cuenta ON cuenta.NumeroCuenta = estado.NumeroCuenta
    JOIN dbo.Tipo_Cuenta_Ahorros tipoCuenta ON tipoCuenta.Id = cuenta.TipoCuentaId
    WHERE estado.IdEstadoCuenta = @inIdEstadoCuenta AND estado.EstaAbierto = 1;

    IF @NumeroCuenta IS NULL RETURN;

    DECLARE @IdInteres INT = 
    (SELECT Id FROM dbo.Tipos_Movimiento WHERE Nombre = 'Intereses Mensuales');
    DECLARE @IdComisionATM INT = 
    (SELECT Id FROM dbo.Tipos_Movimiento WHERE Nombre = 'Comision Exceso ATM');
    DECLARE @IdComisionHumano INT = 
    (SELECT Id FROM dbo.Tipos_Movimiento WHERE Nombre = 'Comision Exceso Ventana');
    DECLARE @IdMulta INT = 
    (SELECT Id FROM dbo.Tipos_Movimiento WHERE Nombre = 'Multa Saldo Minimo');
    DECLARE @IdCargo INT = 
    (SELECT Id FROM dbo.Tipos_Movimiento WHERE Nombre = 'Cargo Servicio Mensual');

    DECLARE @Aplicado BIT;
    DECLARE @Monto DECIMAL(12,2);
    DECLARE @MontoAplicar DECIMAL(12,2);

    BEGIN TRY
        -- Se calcula el interés sobre el saldo mínimo, tasa anual dividida entre 12
        

        -- Intereses sobre el saldo mínimo, tasa anual dividida entre 12
        SET @MontoAplicar = CAST(ROUND(@SaldoMinimo * @Tasa / 100.0 / 12.0, 2) AS DECIMAL(12,2));
        EXEC dbo.SpAplicarMovimientoEstadoCuenta
            @inNumeroCuenta = @NumeroCuenta,
            @IdEstadoCuenta = @inIdEstadoCuenta,
            @inIdTipoMovimiento = @IdInteres,
            @inMonto = @MontoAplicar,
            @inDescripcion = N'Intereses mensuales',
            @outAplicado = @Aplicado OUTPUT,
            @outMonto = @Monto OUTPUT;
        
        -- Exceso de operaciones en cajero automático
        IF @CantATM > @MaxATM
        BEGIN
            SET @MontoAplicar = (@CantATM - @MaxATM) * @ComisionATM;
            EXEC dbo.SpAplicarMovimientoEstadoCuenta
                @inNumeroCuenta = @NumeroCuenta,
                @IdEstadoCuenta = @inIdEstadoCuenta,
                @inIdTipoMovimiento = @IdComisionATM,
                @inMonto = @MontoAplicar,
                @inDescripcion = N'Comisión por exceso de operaciones en cajero automático',
                @outAplicado = @Aplicado OUTPUT,
                @outMonto = @Monto OUTPUT;
        END;

        -- Exceso de operaciones en humano
        IF @CantHumano > @MaxHumano
        BEGIN
            SET @MontoAplicar = (@CantHumano - @MaxHumano) * @ComisionHumano;
            EXEC dbo.SpAplicarMovimientoEstadoCuenta
                @inNumeroCuenta = @NumeroCuenta,
                @IdEstadoCuenta = @inIdEstadoCuenta,
                @inIdTipoMovimiento = @IdComisionHumano,
                @inMonto = @MontoAplicar,
                @inDescripcion = N'Comisión por exceso de operaciones en humano',
                @outAplicado = @Aplicado OUTPUT,
                @outMonto = @Monto OUTPUT;
        END;


        -- Multa si el saldo estuvo por debajo del mínimo permitido
        IF EXISTS (SELECT 1 FROM #EstadosCuentaCierre WHERE IdEstadoCuenta = @inIdEstadoCuenta AND saldoMinimo < @SaldoMinPermitido)
        BEGIN
            EXEC dbo.SpAplicarMovimientoEstadoCuenta
                @inNumeroCuenta = @NumeroCuenta,
                @IdEstadoCuenta = @inIdEstadoCuenta,
                @inIdTipoMovimiento = @IdMulta,
                @inMonto = @Multa,
                @inDescripcion = N'Multa por saldo mínimo',
                @outAplicado = @Aplicado OUTPUT,
                @outMonto = @Monto OUTPUT;
        END;
        -- Cargo por servicio
        EXEC dbo.SpAplicarMovimientoEstadoCuenta
            @inNumeroCuenta = @NumeroCuenta,
            @IdEstadoCuenta = @inIdEstadoCuenta,
            @inIdTipoMovimiento = @IdCargo,
            @inMonto = @CargoMensual,
            @inDescripcion = N'Cargo por servicio mensual',
            @outAplicado = @Aplicado OUTPUT,
            @outMonto = @Monto OUTPUT;


       
        
        DECLARE @SaldoFinal DECIMAL(12,2) = (SELECT saldo_final FROM #EstadosCuentaCierre WHERE IdEstadoCuenta = @inIdEstadoCuenta);
        DECLARE @SaldoMinimoFinal DECIMAL(12,2) = (SELECT saldoMinimo FROM #EstadosCuentaCierre WHERE IdEstadoCuenta = @inIdEstadoCuenta);
        DECLARE @NuevoInicio DATE = DATEADD(DAY, 1, @FechaFin);
        DECLARE @NuevoFin DATE = DATEADD(MONTH, DATEDIFF(MONTH, @FechaCreacion, @FechaFin) + 1, @FechaCreacion);

        UPDATE #EstadosCuentaCierre
        SET saldo_final = @SaldoFinal,
            saldoMinimo = @SaldoMinimoFinal,
            EstaAbierto = 0
        WHERE IdEstadoCuenta = @inIdEstadoCuenta;

        INSERT INTO #EstadosCuentaCierre
            (IdEstadoCuenta, NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo,
             saldo_final, cantOpATM, cantOpHumano, EstaAbierto)
        SELECT ISNULL(MAX(IdEstadoCuenta), 0) + 1,
               @NumeroCuenta,
               @NuevoInicio,
               @NuevoFin,
               @SaldoActual,
               @SaldoActual,
               NULL,
               0,
               0,
               1
        FROM #EstadosCuentaCierre;

    END TRY
    BEGIN CATCH
        INSERT INTO dbo.ErrorLog (Fecha, Mensaje, CodigoError, StackTrace)
        VALUES (
            GETDATE(),
            'Error al cerrar estado de cuenta: ' + @NumeroCuenta,
            500003,
            CONCAT(ERROR_PROCEDURE(), ' - Linea:', ERROR_LINE(), ' - ', ERROR_SEVERITY(), ' - ', ERROR_STATE())
        );
        PRINT 'Error al cerrar estado de cuenta: ' + @NumeroCuenta + '. Error: ' + ERROR_MESSAGE();
        THROW;
    END CATCH;
END
GO
