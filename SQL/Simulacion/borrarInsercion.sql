USE CuentaAhorro;
GO

SET XACT_ABORT ON;

BEGIN TRAN;

DELETE FROM dbo.ErrorLog;
DELETE FROM dbo.FechaProcesada;
DELETE FROM dbo.Bitacora;
DELETE FROM dbo.Movimiento;
DELETE FROM dbo.Usuarios_Ver;
DELETE FROM dbo.Estado_de_Cuenta;
DELETE FROM dbo.Beneficiario;
DELETE FROM dbo.Usuario;
DELETE FROM dbo.Cuenta;
DELETE FROM dbo.Persona;

DBCC CHECKIDENT ('dbo.ErrorLog', RESEED, 0);
DBCC CHECKIDENT ('dbo.Bitacora', RESEED, 0);
DBCC CHECKIDENT ('dbo.Movimiento', RESEED, 0);
DBCC CHECKIDENT ('dbo.Usuarios_Ver', RESEED, 0);
DBCC CHECKIDENT ('dbo.Estado_de_Cuenta', RESEED, 0);
DBCC CHECKIDENT ('dbo.Beneficiario', RESEED, 0);
DBCC CHECKIDENT ('dbo.Usuario', RESEED, 0);
DBCC CHECKIDENT ('dbo.Cuenta', RESEED, 0);
DBCC CHECKIDENT ('dbo.Persona', RESEED, 0);

COMMIT;
GO