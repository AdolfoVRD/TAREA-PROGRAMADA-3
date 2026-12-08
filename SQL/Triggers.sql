
CREATE OR ALTER TRIGGER dbo.TrAbrirPrimerEstadoCuenta
ON dbo.Cuenta
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.Estado_de_Cuenta (NumeroCuenta, fechaInicio, fechafin, saldoinicial, saldoMinimo, saldo_final)
    SELECT cuentaNueva.NumeroCuenta,
           cuentaNueva.FechaCreacion,
           DATEADD(MONTH, 1, cuentaNueva.FechaCreacion),
           cuentaNueva.Saldo,
           cuentaNueva.Saldo,
           cuentaNueva.Saldo
    FROM inserted cuentaNueva;
END
GO

IF OBJECT_ID(N'dbo.Comprobante', N'U') IS NULL
BEGIN
    SELECT TOP (0)
           GETDATE() AS Fecha,
           movimiento.NumeroCuenta,
           tipo.Id AS IdTipoMovimiento,
           movimiento.Monto,
           cuenta.Saldo AS SaldoAnterior,
           cuenta.Saldo AS SaldoNuevo
    INTO dbo.Comprobante
    FROM dbo.Movimiento AS movimiento
    JOIN dbo.Cuenta AS cuenta ON cuenta.NumeroCuenta = movimiento.NumeroCuenta
    JOIN dbo.Tipos_Movimiento AS tipo ON tipo.Id = movimiento.IdTipoMovimiento;
END
GO

CREATE OR ALTER TRIGGER dbo.TrGenerarComprobanteMovimiento
ON dbo.Movimiento
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN
        INSERT INTO dbo.Comprobante (Fecha, NumeroCuenta, IdTipoMovimiento, Monto, SaldoAnterior, SaldoNuevo)
        SELECT movimiento.Fecha, movimiento.NumeroCuenta, movimiento.IdTipoMovimiento, movimiento.Monto, cuenta.Saldo,
               CASE 
                   WHEN tipo.Accion = 'Credito' THEN cuenta.Saldo + movimiento.Monto
                   WHEN tipo.Accion = 'Debito' THEN cuenta.Saldo - movimiento.Monto
                   ELSE cuenta.Saldo
               END AS SaldoNuevo
        FROM inserted movimiento
        JOIN dbo.Cuenta cuenta ON cuenta.NumeroCuenta = movimiento.NumeroCuenta
        JOIN dbo.Tipos_Movimiento tipo ON tipo.Id = movimiento.IdTipoMovimiento;
    END
END
    