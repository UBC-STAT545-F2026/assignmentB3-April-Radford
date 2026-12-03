# NBAC Fire to LidarBC LiDAR Coverage

A Shiny app that finds airborne LiDAR data from [LidarBC](https://www2.gov.bc.ca/gov/content/data/geographic-data-services/lidarbc) covering British Columbia wildfires, so you can see which fires have LiDAR coverage and download the files without already knowing a fire's ID.

Made by April Radford for STAT 545B, Assignment B3. The app can be accessed at: https://aprilrad.shinyapps.io/lidar_dashboard/ .

## What the app does

Choose a fire year, then a fire. The app finds every LidarBC point-cloud tile that overlaps that fire's perimeter and shows them on a map, coloured by the year the LiDAR was acquired. You can filter by acquisition year and get download links for each tile or a text file of links for all the tiles currently shown.

-   FEATURE 1: Plot showing map of LiDAR data coverage of selected fire ID
-   FEATURE 2: Table showing LiDAR download links
-   FEATURE 3: Downloadable text file of LiDAR download links
-   FEATURE 4: LiDAR data itself is filter-able by year
-   FEATURE 5: Interactive pop-ups on map for each LiDAR tile

## Quick start

1.  Install the packages:

    ``` r
    install.packages(c("shiny", "sf", "rstac", "leaflet", "DT",
                       "dplyr", "purrr", "tibble", "jsonlite"))
    ```

2.  Make sure the prepared fire file exists at `lidar_dashboard/data/nbac_bc_since_2020.gpkg`. If it doesn't, build it first (see [Data preparation](#data-preparation)).

3.  From the project folder, run:

    ``` r
    shiny::runApp("lidar_dashboard")
    ```

An internet connection is required: the LiDAR search queries an online catalogue each time you click **Find LiDAR**.

## How to use the app

1.  Choose a **fire year**.
2.  Choose a **fire** from the list for that year. Fires are labelled with their NBAC fire ID (NFIREID) and size in hectares, largest first.
3.  Click **Find LiDAR**. The search can take a while for large fires. The map zooms to the fire and draws the overlapping LiDAR tiles.
4.  Use the **LiDAR acquisition years** checkboxes to show or hide years. The map, the table and the download list all follow your selection.
5.  Click a tile on the map, or use the table, to get download links: LAZ for every tile, and COPC where one is available.
6.  Click **Download LAZ URL list** to save a text file with one LAZ link per line (for the years currently shown). The list can be used with a download tool such as `wget -i`.

**Notes**

-   Changing the year or fire dropdowns does not start a new search. Only the **Find LiDAR** button does.
-   The map redraws and zooms back to the fire whenever you change the year checkboxes.
-   The map stays blank until the first search.
-   Individual LAZ files can be large. Check how many tiles are shown before downloading them all.

## Data sources

| Data                    | Source                                                                                                                                                                                                  | Used for                                                                                                                     |
|------------------------|------------------------|------------------------|
| Fire perimeters         | National Burned Area Composite (NBAC), Canadian Wildland Fire Information System (CWFIS) Datamart: <https://cwfis.cfs.nrcan.gc.ca/datamart/download/nbac>                                               | Fire polygons and attributes (`NFIREID`, `YEAR`, `POLY_HA`, `FIRECAUS`). Version used: `NBAC_1972to2025_20260513` shapefile. |
| BC boundary             | R package [`bcmaps`](https://github.com/bcgov/bcmaps) (`bc_bound()`)                                                                                                                                    | Keeping only fires that intersect BC when preparing the data.                                                                |
| LiDAR tile index        | `stac-pointcloud-bc`, a STAC catalogue of LidarBC point clouds maintained by New Graph Environment: <https://github.com/NewGraphEnvironment/stac_pointcloud_bc> (served from `https://images.a11s.one`) | Searching for tiles by location, and the tile footprints, acquisition years, point counts and download links.                |
| LiDAR point-cloud files | LidarBC, hosted by the Province of British Columbia                                                                                                                                                     | The LAZ files the download links point to.                                                                                   |
| COPC files              | Natural Resources Canada CanElevation, as linked by the catalogue above                                                                                                                                 | The COPC links, only for tiles where the catalogue provides one.                                                             |

Check each source's own page for its licence and terms of use before reusing or redistributing the data.

## Data preparation {#data-preparation}

The national NBAC file is large, so the app doesn't read it directly. It uses a filtered dataset that only includes fires from 2020-2025. You could alter this by filtering the source NBAC file to your years of interest using the following steps:

1.  Read the NBAC shapefile and keep the columns `NFIREID`, `YEAR`, `POLY_HA` and `FIRECAUS`.
2.  Keep only fires from your desired year onward.
3.  Keep fires that intersect British Columbia, using the boundary from `bcmaps`.
4.  Save the result in lon/lat (EPSG:4326).

## How the app finds LiDAR for a fire

1.  The selected fire's polygon is read from the prepared file.
2.  The fire's bounding box is sent to the LidarBC STAC catalogue, which returns every tile whose extent touches that box. Results come back in pages and are fetched until none are left.
3.  For each tile, the app reads the acquisition year, point count, LAZ link, optional COPC link and the tile's footprint.
4.  A bounding box also catches tiles near the corners that don't touch the fire, so the app keeps only tiles that actually intersect the fire polygon. This test is done in BC Albers (EPSG:3005), a metre-based projection suited to BC.
5.  The tiles are converted back to lon/lat (EPSG:4326) for the map.

## Limitations

-   **The tile index is not an official LidarBC service.** It is a third-party catalogue and may be incomplete, change, or go offline. Its own documentation lists files it leaves out. If a fire shows no LiDAR, check the [LidarBC portal](https://lidar.gov.bc.ca/) before concluding there is none.
-   **Coverage means tile footprints, not point density.** A tile can overlap a fire and still have few points inside it.
-   **The year is a delivery year, not a flight date.** It comes from the catalogue's delivery information, so a tile from the same year as a fire could have been collected before or after it.
-   **Fires on the BC border** may be included even if most of the fire is outside BC.
-   **Only fires from 2020-2025 are included** in the current version

## Project structure

```         
assignmentB3-April-Radford/
└── lidar_dashboard/
    ├── app.R                              # the Shiny app
    ├── README.md
    ├── reflection.md                      # reflection on Gen AI use
    └── data/
        └── nbac_bc_since_2020.gpkg        # prepared fire data read by the app
```
