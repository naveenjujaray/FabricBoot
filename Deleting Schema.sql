/*======================================================================
Drop all tables in a schema and then the schema itself
Fabric / Synapse Warehouse compatible
======================================================================*/
SET NOCOUNT ON;

DECLARE @Schema nvarchar(128);
DECLARE @qSchema nvarchar(260);
DECLARE @sql nvarchar(max);

SET @Schema = N'dbo_Source';
SET @qSchema = QUOTENAME(@Schema);

-----------------------------------------------------------------------
-- 1) Drop all tables in the schema
-----------------------------------------------------------------------
SELECT @sql = STRING_AGG('DROP TABLE IF EXISTS ' + QUOTENAME(@Schema) + '.' + QUOTENAME(name) + ';', CHAR(10))
FROM sys.tables
WHERE schema_id = SCHEMA_ID(@Schema);

IF @sql IS NOT NULL
    EXEC sp_executesql @sql;

-----------------------------------------------------------------------
-- 2) Drop the schema itself
-----------------------------------------------------------------------
IF EXISTS (SELECT 1 FROM sys.schemas WHERE name = @Schema)
BEGIN
    SET @sql = 'DROP SCHEMA ' + @qSchema + ';';
    EXEC sp_executesql @sql;
END;

PRINT 'Schema ' + @Schema + ' and all its tables have been dropped.';
