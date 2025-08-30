SET NOCOUNT ON

DECLARE @SrcSchema nvarchar(128) = N'dbo_Stagging';
DECLARE @DstSchema nvarchar(128) = N'dbo_Source';

IF OBJECT_ID('tempdb..#Work') IS NOT NULL DROP TABLE #Work;
CREATE TABLE #Work (rn int IDENTITY(1,1) PRIMARY KEY, TableName nvarchar(128));

-- Collect all staging tables
INSERT INTO #Work(TableName)
SELECT TABLE_NAME
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = @SrcSchema
  AND TABLE_TYPE = 'BASE TABLE';

DECLARE
  @i int = 1,
  @n int = (SELECT COUNT(*) FROM #Work),
  @T nvarchar(128),
  @pkJoin nvarchar(MAX),
  @pkList nvarchar(MAX),
  @firstPk nvarchar(128),
  @diffExpr nvarchar(MAX),
  @rejectNulls nvarchar(MAX),
  @updateCols nvarchar(MAX),
  @insertCols nvarchar(MAX),
  @sql nvarchar(MAX);

WHILE @i <= @n
BEGIN
    SELECT @T = TableName FROM #Work WHERE rn = @i;

    -- Primary key metadata
    SELECT
        @pkJoin = (
            SELECT STRING_AGG(
                CAST('S.' + QUOTENAME(kcu.COLUMN_NAME) + ' = T.' + QUOTENAME(kcu.COLUMN_NAME) AS nvarchar(MAX)),
                ' AND '
            ) WITHIN GROUP (ORDER BY kcu.ORDINAL_POSITION)
            FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
            JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                AND tc.TABLE_NAME = kcu.TABLE_NAME
            WHERE tc.TABLE_SCHEMA = @SrcSchema
              AND tc.TABLE_NAME = @T
              AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
        ),
        @pkList = (
            SELECT STRING_AGG(
                CAST(QUOTENAME(kcu.COLUMN_NAME) AS nvarchar(MAX)),
                ', '
            ) WITHIN GROUP (ORDER BY kcu.ORDINAL_POSITION)
            FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
            JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                AND tc.TABLE_NAME = kcu.TABLE_NAME
            WHERE tc.TABLE_SCHEMA = @SrcSchema
              AND tc.TABLE_NAME = @T
              AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
        ),
        @firstPk = (
            SELECT MIN(kcu.COLUMN_NAME)
            FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
            JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                AND tc.TABLE_NAME = kcu.TABLE_NAME
            WHERE tc.TABLE_SCHEMA = @SrcSchema
              AND tc.TABLE_NAME = @T
              AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
        );

    -- Null-safe diff for non-PK, non-UpdateFlag columns
    SELECT @diffExpr = (
        SELECT STRING_AGG(
            CAST(
                '('
                + '(S.' + QUOTENAME(c.COLUMN_NAME) + ' <> T.' + QUOTENAME(c.COLUMN_NAME) + ')'
                + ' OR (S.' + QUOTENAME(c.COLUMN_NAME) + ' IS NULL AND T.' + QUOTENAME(c.COLUMN_NAME) + ' IS NOT NULL)'
                + ' OR (S.' + QUOTENAME(c.COLUMN_NAME) + ' IS NOT NULL AND T.' + QUOTENAME(c.COLUMN_NAME) + ' IS NULL)'
                + ')' AS nvarchar(MAX)
            ),
            ' OR '
        )
        FROM INFORMATION_SCHEMA.COLUMNS c
        WHERE c.TABLE_SCHEMA = @SrcSchema
          AND c.TABLE_NAME = @T
          AND c.COLUMN_NAME <> 'UpdateFlag'
          AND (@pkList IS NULL OR c.COLUMN_NAME NOT IN (
                SELECT kcu.COLUMN_NAME
                FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
                JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                    ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                    AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                    AND tc.TABLE_NAME = kcu.TABLE_NAME
                WHERE tc.TABLE_SCHEMA = @SrcSchema
                  AND tc.TABLE_NAME = @T
                  AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
          ))
    );

    -- Mandatory NOT NULL columns to reject
    SELECT @rejectNulls = (
        SELECT STRING_AGG(
            CAST('S.' + QUOTENAME(c.COLUMN_NAME) + ' IS NULL' AS nvarchar(MAX)),
            ' OR '
        )
        FROM INFORMATION_SCHEMA.COLUMNS c
        WHERE c.TABLE_SCHEMA = @SrcSchema
          AND c.TABLE_NAME = @T
          AND c.IS_NULLABLE = 'NO'
          AND c.COLUMN_NAME <> 'UpdateFlag'
          AND (@pkList IS NULL OR c.COLUMN_NAME NOT IN (
                SELECT kcu.COLUMN_NAME
                FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
                JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                    ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                    AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                    AND tc.TABLE_NAME = kcu.TABLE_NAME
                WHERE tc.TABLE_SCHEMA = @SrcSchema
                  AND tc.TABLE_NAME = @T
                  AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
          ))
    );

    IF @diffExpr IS NULL SET @diffExpr = N'1=0';
    IF @rejectNulls IS NULL SET @rejectNulls = N'1=0';

    -- Build update column list for source updates
    SELECT @updateCols = STRING_AGG(
        CAST('T.' + QUOTENAME(c.COLUMN_NAME) + ' = S.' + QUOTENAME(c.COLUMN_NAME) AS nvarchar(MAX)),
        ', '
    )
    FROM INFORMATION_SCHEMA.COLUMNS c
    WHERE c.TABLE_SCHEMA = @SrcSchema
      AND c.TABLE_NAME = @T
      AND c.COLUMN_NAME <> 'UpdateFlag'
      AND (@pkList IS NULL OR c.COLUMN_NAME NOT IN (
            SELECT kcu.COLUMN_NAME
            FROM INFORMATION_SCHEMA.TABLE_CONSTRAINTS tc
            JOIN INFORMATION_SCHEMA.KEY_COLUMN_USAGE kcu
                ON tc.CONSTRAINT_NAME = kcu.CONSTRAINT_NAME
                AND tc.TABLE_SCHEMA = kcu.TABLE_SCHEMA
                AND tc.TABLE_NAME = kcu.TABLE_NAME
            WHERE tc.TABLE_SCHEMA = @SrcSchema
              AND tc.TABLE_NAME = @T
              AND tc.CONSTRAINT_TYPE = 'PRIMARY KEY'
      ));

    -- Insert column list for source inserts
    SELECT @insertCols = STRING_AGG(
        CAST(QUOTENAME(c.COLUMN_NAME) AS nvarchar(MAX)),
        ', '
    )
    FROM INFORMATION_SCHEMA.COLUMNS c
    WHERE c.TABLE_SCHEMA = @SrcSchema
      AND c.TABLE_NAME = @T
      AND c.COLUMN_NAME <> 'UpdateFlag';

    -- 1) Delta flagging in staging
    IF @pkJoin IS NOT NULL AND @firstPk IS NOT NULL
    BEGIN
        SET @sql = N'
            UPDATE S
            SET UpdateFlag =
                CASE
                    WHEN S.UpdateFlag <> 2 AND (' + @rejectNulls + N') THEN 3  -- DD_REJECT
                    WHEN T.' + QUOTENAME(@firstPk) + N' IS NULL THEN 0          -- DD_INSERT
                    WHEN T.' + QUOTENAME(@firstPk) + N' IS NOT NULL AND (' + @diffExpr + N') THEN 1  -- DD_UPDATE
                    ELSE S.UpdateFlag
                END
            FROM ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' AS S
            LEFT JOIN ' + QUOTENAME(@DstSchema) + N'.' + QUOTENAME(@T) + N' AS T
            ON ' + @pkJoin + N';';
        EXEC sp_executesql @sql;
    END;

    -- 2) Insert delete markers into staging for rows missing in staging but present in destination
    IF @pkList IS NOT NULL AND @pkJoin IS NOT NULL AND @firstPk IS NOT NULL
    BEGIN
        SET @sql = N'
            INSERT INTO ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' (' + @pkList + N', UpdateFlag)
            SELECT ' + @pkList + N', 2  -- DD_DELETE
            FROM ' + QUOTENAME(@DstSchema) + N'.' + QUOTENAME(@T) + N' AS T
            LEFT JOIN ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' AS S
            ON ' + @pkJoin + N'
            WHERE S.' + QUOTENAME(@firstPk) + N' IS NULL;';
        EXEC sp_executesql @sql;
    END;

    -- 3) Apply changes to source schema

    -- Deletes (both DD_DELETE and DD_REJECT)
    IF @pkJoin IS NOT NULL
    BEGIN
        SET @sql = N'
            DELETE T
            FROM ' + QUOTENAME(@DstSchema) + N'.' + QUOTENAME(@T) + N' AS T
            JOIN ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' AS S
              ON ' + @pkJoin + N'
            WHERE S.UpdateFlag IN (2, 3);';
        EXEC sp_executesql @sql;
    END;

    -- Updates (DD_UPDATE)
    IF @updateCols IS NOT NULL AND @pkJoin IS NOT NULL
    BEGIN
        SET @sql = N'
            UPDATE T
            SET ' + @updateCols + N'
            FROM ' + QUOTENAME(@DstSchema) + N'.' + QUOTENAME(@T) + N' AS T
            JOIN ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' AS S
              ON ' + @pkJoin + N'
            WHERE S.UpdateFlag = 1;';
        EXEC sp_executesql @sql;
    END;

    -- Inserts (DD_INSERT)
    IF @insertCols IS NOT NULL
    BEGIN
        SET @sql = N'
            INSERT INTO ' + QUOTENAME(@DstSchema) + N'.' + QUOTENAME(@T) + N' (' + @insertCols + N')
            SELECT ' + @insertCols + N'
            FROM ' + QUOTENAME(@SrcSchema) + N'.' + QUOTENAME(@T) + N' AS S
            WHERE S.UpdateFlag = 0;';
        EXEC sp_executesql @sql;
    END;

    SET @i = @i + 1;
END;
