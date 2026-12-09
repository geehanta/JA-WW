/* ==========================================================================
   JA-WW master database – one-time setup on SQL Server 2022 (10.0.49.214)
   Run in SSMS (or Azure Data Studio) as someone with sysadmin / dbcreator +
   securityadmin rights. Then run 01_create_tables.sql.

   BEFORE RUNNING: replace  CHANGE_ME_Strong_Password_123  below with a long
   password (16+ chars). Put the same password in the Console's .env file
   (JAWW_SQL_PASSWORD). Don't email or chat it.

   Requires "SQL Server and Windows Authentication mode" (mixed mode) on the
   server: SSMS > server Properties > Security. Changing it needs a service
   restart – ask the DBA if it isn't already enabled.
   ========================================================================== */

-- 1. The database ------------------------------------------------------------
IF DB_ID(N'JA_WW') IS NULL
    CREATE DATABASE JA_WW;
GO

-- 2. A SQL login just for the Console (not a Windows account, so a wrong
--    password can never lock your domain account). -------------------------
IF SUSER_ID(N'jaww_app') IS NULL
    CREATE LOGIN jaww_app
        WITH PASSWORD = N'CHANGE_ME_Strong_Password_123',
             DEFAULT_DATABASE = JA_WW,
             CHECK_POLICY = ON,
             CHECK_EXPIRATION = OFF;   -- a service account must not expire
GO

-- 3. Database user with read/write rights only ---------------------------------
USE JA_WW;
GO
IF USER_ID(N'jaww_app') IS NULL
    CREATE USER jaww_app FOR LOGIN jaww_app;
GO
ALTER ROLE db_datareader ADD MEMBER jaww_app;
ALTER ROLE db_datawriter ADD MEMBER jaww_app;
GO

/* Optional: let the Console create/upgrade its own tables instead of running
   01_create_tables.sql by hand (and for future schema additions):
       ALTER ROLE db_ddladmin ADD MEMBER jaww_app;
*/

-- 4. Check ------------------------------------------------------------------------
SELECT name, type_desc, default_database_name
FROM sys.server_principals WHERE name = N'jaww_app';
GO
