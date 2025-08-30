/*======================================================================
Clone all tables from dbo to dbo_Source in Fabric / Synapse Warehouse
Only tables and data are copied; constraints, indexes, triggers are skipped
======================================================================*/
SET NOCOUNT ON;

DECLARE @SrcSchema nvarchar(128);
DECLARE @DstSchema nvarchar(128);
DECLARE @sql nvarchar(max);

SET @SrcSchema = N'dbo';
SET @DstSchema = N'dbo_Source';

-----------------------------------------------------------------------
-- 1. Create destination schema if it doesn't exist
-----------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = @DstSchema)
BEGIN
    SET @sql = 'CREATE SCHEMA ' + QUOTENAME(@DstSchema) + ';';
    EXEC sp_executesql @sql;
END;

-----------------------------------------------------------------------
-- 2. Generate SELECT INTO statements for all tables in source schema
-----------------------------------------------------------------------
SELECT @sql = STRING_AGG(
    'IF OBJECT_ID(''' + @DstSchema + '.' + t.name + ''', ''U'') IS NOT NULL DROP TABLE ' 
    + QUOTENAME(@DstSchema) + '.' + QUOTENAME(t.name) + ';' + CHAR(13) +
    'SELECT * INTO ' + QUOTENAME(@DstSchema) + '.' + QUOTENAME(t.name) +
    ' FROM ' + QUOTENAME(@SrcSchema) + '.' + QUOTENAME(t.name) + ';'
, CHAR(13) + CHAR(10))
FROM sys.tables t
WHERE schema_id = SCHEMA_ID(@SrcSchema);

-----------------------------------------------------------------------
-- 3. Execute the batch to copy all tables and data
-----------------------------------------------------------------------
EXEC sp_executesql @sql;

PRINT 'Completed cloning all dbo.* tables to dbo_Source.* (data only).';
