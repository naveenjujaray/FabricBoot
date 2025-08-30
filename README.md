# Update Strategy Transformation in Microsoft Fabric

## Overview of Prior Steps

### Source Data Overview

- **dbo_Source** serves as the primary data repository.
- **dbo_Stagging** is the staging area where the **UpdateFlag** column has not yet been introduced.

![Step 1](Images/Source%20Information.png)

![Step 2](Images/Before%20Existing%20Transformation.png)

### Existing Transformations

![Step 3](Images/Existing%20Transformations.png)

The **dbo_Source** table initially lacks the **UpdateFlag** column. This column is added as part of the transformation process before the data is transferred to the staging table, **dbo_Stagging**, which facilitates comprehensive update processing.

![Step 4](Images/After%20Existing%20Transformation.png)

> The dataset is now prepared to implement the update strategy effectively.

## Update Strategy Implementation

### Pipeline Overview

![Step 5](Images/Update%20Strategy%20Pipeline.png)

Following a successful pipeline execution:

![Step 6](Images/Source%20Information%20Final%20.png)
