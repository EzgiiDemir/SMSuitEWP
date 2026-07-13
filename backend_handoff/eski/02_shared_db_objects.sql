-- 02_shared_db_objects.sql
-- SADECE paylaşılan ana DB'de çalıştırılır (örn. SMSUIT) — kullanıcı girişi
-- ve denetim günlüğü tüm firmalar için ortaktır, firma bazlı DB'lerde YOKTUR.

-- ── EWP_USERS ────────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_USERS' AND schema_id = SCHEMA_ID('dbo'))
BEGIN
    CREATE TABLE dbo.EWP_USERS (
        UserCode     NVARCHAR(50)   NOT NULL PRIMARY KEY,
        PasswordHash NVARCHAR(512)  NOT NULL,  -- SHA-256 hex, lowercase (Dart crypto paketiyle uyumlu)
        DisplayName  NVARCHAR(100)  NOT NULL DEFAULT 'Kullanici',
        Role         NVARCHAR(50)   NOT NULL DEFAULT 'Custom',
        AllowedFirms NVARCHAR(500)  NULL,      -- virgülle ayrılmış firma açıklamaları; NULL = tüm firmalar
        IsActive     BIT            NOT NULL DEFAULT 1,
        CreatedAt    DATETIME2      NOT NULL DEFAULT GETDATE(),
        UpdatedAt    DATETIME2      NOT NULL DEFAULT GETDATE()
    );
END
GO

-- ── EWP_AUDIT_LOG ────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_AUDIT_LOG' AND schema_id = SCHEMA_ID('dbo'))
BEGIN
    CREATE TABLE dbo.EWP_AUDIT_LOG (
        Id         BIGINT IDENTITY(1,1) PRIMARY KEY,
        UserCode   VARCHAR(50)   NULL,
        FirmName   VARCHAR(50)   NULL,
        ActionType VARCHAR(50)   NOT NULL,
        EntityType VARCHAR(50)   NULL,
        EntityId   VARCHAR(100)  NULL,
        Details    NVARCHAR(MAX) NULL,
        IpAddress  VARCHAR(50)   NULL,
        Timestamp  DATETIME2     NOT NULL DEFAULT GETDATE()
    );
END
GO

-- ── EWP_ValidateLogin — şifre karşılaştırması SQL tarafında yapılır ────────
CREATE OR ALTER PROCEDURE dbo.EWP_ValidateLogin
    @Code         NVARCHAR(50),
    @PasswordHash NVARCHAR(512)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT UserCode, DisplayName, Role, AllowedFirms
    FROM dbo.EWP_USERS
    WHERE UserCode = @Code AND PasswordHash = @PasswordHash AND IsActive = 1;
END
GO

-- ── EWP_LogAudit ────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_LogAudit
    @ActionType VARCHAR(50),
    @UserCode   VARCHAR(50)  = NULL,
    @FirmName   VARCHAR(50)  = NULL,
    @EntityType VARCHAR(50)  = NULL,
    @EntityId   VARCHAR(100) = NULL,
    @Details    NVARCHAR(MAX) = NULL,
    @IpAddress  VARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.EWP_AUDIT_LOG (UserCode, FirmName, ActionType, EntityType, EntityId, Details, IpAddress)
    VALUES (@UserCode, @FirmName, @ActionType, @EntityType, @EntityId, @Details, @IpAddress);
END
GO

-- ── EWP_ChangePassword ──────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_ChangePassword
    @Code    NVARCHAR(50),
    @OldHash NVARCHAR(512),
    @NewHash NVARCHAR(512)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_USERS
    SET PasswordHash = @NewHash, UpdatedAt = GETDATE()
    WHERE UserCode = @Code AND PasswordHash = @OldHash AND IsActive = 1;
    SELECT @@ROWCOUNT AS RowsAffected;
END
GO

-- ── EWP_UpdateDisplayName ───────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_UpdateDisplayName
    @Code        NVARCHAR(50),
    @DisplayName NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_USERS SET DisplayName = @DisplayName, UpdatedAt = GETDATE() WHERE UserCode = @Code;
END
GO
