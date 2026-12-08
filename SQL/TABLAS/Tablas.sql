USE CuentaAhorro;
GO
DROP TABLE IF EXISTS dbo.Tipos_Doc;
DROP TABLE IF EXISTS dbo.Tipos_Moneda;
DROP TABLE IF EXISTS dbo.Parentezco;
DROP TABLE IF EXISTS dbo.Tipo_Cuenta_Ahorros;
DROP TABLE IF EXISTS dbo.Tipos_Movimiento;
DROP TABLE IF EXISTS dbo.TipoOpreacionesBitacora;
DROP TABLE IF EXISTS dbo.ErrorLog;

CREATE TABLE dbo.Tipos_Doc(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(32) NOT NULL
);

CREATE TABLE dbo.Tipos_Moneda(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(64) NOT NULL,
    Simbolo NVARCHAR(16) NOT NULL
);

CREATE TABLE dbo.Parentezco(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(32) NOT NULL
);

CREATE TABLE dbo.Tipo_Cuenta_Ahorros(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(64) NOT NULL,
    IdTipoMoneda INT NOT NULL,
    SaldoMinimo DECIMAL(12,2) NOT NULL,
    MultaSaldoMin DECIMAL(12,2) NOT NULL,
    CargoMensual DECIMAL(12,2) NOT NULL,
    NumRetirosHumano INT NOT NULL,
    NumRetirosAutomatico INT NOT NULL,
    ComisionHumano DECIMAL(12,2) NOT NULL,
    ComisionAutomatico DECIMAL(12,2) NOT NULL,
    MontoMaxSinpeDiario DECIMAL(12,2) NOT NULL,
    ComisionSinpe DECIMAL(12,2) NOT NULL,
    TasaInteresAnual DECIMAL(5,2) NOT NULL,
    FOREIGN KEY (IdTipoMoneda) REFERENCES dbo.Tipos_Moneda(Id)
);

CREATE TABLE dbo.Tipos_Movimiento(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(64) NOT NULL,
    Accion VARCHAR(8) NOT NULL CHECK (Accion IN ('Credito', 'Debito')),
    FlagGeneraComprobante BIT NOT NULL
);

CREATE TABLE dbo.TipoOpreacionesBitacora(
    Id INT PRIMARY KEY,
    Nombre VARCHAR(64) NOT NULL
);
GO

CREATE TABLE dbo.ErrorLog(
    Id INT PRIMARY KEY IDENTITY(1,1),
    Fecha DATETIME NOT NULL DEFAULT GETDATE(),
    Mensaje NVARCHAR(MAX) NOT NULL,
    CodigoError NVARCHAR(256) NULL,
    StackTrace NVARCHAR(MAX) NULL
);

CREATE TABLE dbo.Comprobante(
    Id INT PRIMARY KEY IDENTITY(1,1),
    Fecha DATETIME NOT NULL DEFAULT GETDATE(),
    NumeroCuenta VARCHAR(64) NOT NULL,
    IdTipoMovimiento INT NOT NULL,
    Monto DECIMAL(12,2) NOT NULL,
    SaldoAnterior DECIMAL(12,2) NOT NULL,
    SaldoNuevo DECIMAL(12,2) NOT NULL,
    FOREIGN KEY (IdTipoMovimiento) REFERENCES dbo.Tipos_Movimiento(Id)
);