# Shiny app: LiDAR coverage for NBAC fire polygons
# Made by April Radford
# STAT 545B Assignment B3
# Read README.md for information on data sources

library(shiny)
library(sf)
library(rstac)
library(leaflet)
library(DT)
library(dplyr)
library(purrr)

# SECTION 1: READ DATA (runs once, when the app starts)
NBAC_subset <- st_read("data/nbac_bc_since_2020.gpkg", quiet = TRUE)
# Lookup table without geometry, for the dropdowns
fire_index <- st_drop_geometry(NBAC_subset)
years <- sort(unique(fire_index$YEAR), decreasing = TRUE)

# SECTION 2: GET SELECTED FIRE (function used in server logic)
get_fire <- function(input_fireID, input_year) {
  selected <- NBAC_subset %>%
    filter(
      NFIREID == as.numeric(input_fireID),
      YEAR    == as.numeric(input_year)
    )
  st_transform(selected, 4326) #reproject to EPSG:4326
}

# SECTION 3: GET LIDAR TILES THAT INTERSECT THE FIRE (function used in server logic)
# Returns an sf object of tiles in EPSG:4326, or NULL if there are none.
get_lidar <- function(fire_4326) {
  bb <- st_bbox(fire_4326) #makes bounding box from fire input
  lidar_files <- rstac::stac("https://images.a11s.one") %>%
    stac_search( #searches the collection
      collections = "stac-pointcloud-bc",
      bbox  = as.numeric(bb),
      limit = 500
    ) %>%
    post_request() %>%
    items_fetch()
  
  feats <- lidar_files$features
  if (length(feats) == 0) return(NULL) #if there are no lidar files found
  
  # 3A: tile attributes
  tiles <- tibble(
    id       = map_chr(feats, \(x) x$id),
    delivery = map_chr(feats, \(x) x$properties[["lidarbc:delivery"]]),
    year     = sub(".*/", "", delivery),
    points   = map_dbl(feats, \(x) as.numeric(x$properties[["pc:count"]])),
    laz      = map_chr(feats, \(x) x$assets$laz$href),
    copc     = map_chr(feats, \(x) x$assets$copc$href %||% NA_character_),
    laz_size = map_dbl(feats, \(x) as.numeric(x$assets$laz[["file:size"]]))
  )
  
  geoms <- map(feats, \(x) {
    st_as_sfc(
      as.character(jsonlite::toJSON(x$geometry, auto_unbox = TRUE, digits = NA)),
      GeoJSON = TRUE
    )
  })
  tiles_sf <- st_sf(tiles, geometry = do.call(c, geoms))
  
  # 3C: keep only tiles that touch the fire itself, not just its bounding box
  tiles_3005 <- st_transform(tiles_sf, 3005) #reproject to common crs
  fire_3005  <- st_union(st_make_valid(st_transform(fire_4326, 3005)))
  
  hits <- lengths(st_intersects(tiles_3005, fire_3005)) > 0
  if (!any(hits)) return(NULL) #if there are no intersections of lidar and the actual fire footprint
  
  # 3D: back to lon/lat crs for map
  st_transform(tiles_3005[hits, ], 4326)
}

# SECTION 5: USER INTERFACE

ui <- fluidPage(
  
  #title panel
  titlePanel("NBAC Fire to LidarBC LiDAR Coverage"),
  
  #shaded panel below title for description
  wellPanel(
    h4("About this app"),
    p("This app finds airborne LiDAR data from LidarBC that covers a wildfire. ",
      "It uses fire perimeters from the National Burned Area Composite (NBAC) ",
      "for British Columbia fires since 2020, so you can see which fires have ",
      "LiDAR coverage and download the files without already knowing a fire's ID."),
    
    h4("How to use it"),
    tags$ol(
      tags$li("Choose a fire year."),
      tags$li("Choose a fire from the list for that year."),
      tags$li("Click ", strong("Find LiDAR"), ". The map zooms to the fire, with ",
              "the LiDAR tiles that overlap it coloured by acquisition year."),
      tags$li("Use the year checkboxes to show or hide individual LiDAR years. ",
              "The table and the download list follow your selection."),
      tags$li("Click a tile on the map, or use the table, to get download links ",
              "(LAZ for every tile, COPC where available), or download the full ",
              "list of LAZ links as a text file.")
    ),
    
    p(em("Notes: tiles are shown by footprint, so a tile can overlap a fire and ",
         "still have sparse points there. LAZ files can be hundreds of MB each. "))
  ),
  # LEFT COLUMN: user inputs
  sidebarLayout(
    
    sidebarPanel(
      selectInput("input_year", "Fire year", choices = years, selected = years[1]), #input fire year
      selectInput("input_fireID", "Fire (NFIREID)", choices = NULL), #input fire ID 
      actionButton("go", "Find LiDAR"), #find lidar button
      hr(), # horizontal line to separate search inputs from filters
      uiOutput("year_ui"), # LiDAR year checkboxes (depends on data availability, so it is built after the search)
      downloadButton("dl", "Download LAZ URL list") #download button (content is made by output$dl in the server)
    ),
    
    #main panel (search results)
    mainPanel(
      leafletOutput("map", height = "600px"), #map! hooray!!!! I love maps!!!!
      br(),
      DTOutput("tbl") #Table of tiles with download links, drawn by output$tbl in the server
    )
  )
)


# SECTION 6: SERVER
server <- function(input, output, session) {
  
  # 6A: fill the fire dropdown whenever the year changes
  # observeEvent() runs its code when input$input_year changes (and once at
  # startup, which fills the list for the first year). It doesn't return a
  # value. It just updates the page, here by calling updateSelectInput().
  observeEvent(input$input_year, {
    
    req(input$input_year) # stop if no year is selected yet
    # Fires in the chosen year, one row per fire (areas summed if a fire has several polygons) 
    fires_yr <- fire_index %>%
      filter(YEAR == as.numeric(input$input_year), !is.na(NFIREID)) %>%
      group_by(NFIREID) %>%
      summarise(POLY_HA = sum(POLY_HA, na.rm = TRUE), .groups = "drop") %>%
      arrange(NFIREID)
    
    #if a year has no fires, empty the dropdown and stop
    if (nrow(fires_yr) == 0) {
      updateSelectInput(session, "input_fireID", choices = character(0))
      return()
    }
    
    # scientific = FALSE stops round IDs like 100000 turning into "1e+05"
    ids <- format(fires_yr$NFIREID, scientific = FALSE, trim = TRUE)
    
    # What the user sees in the dropdown, e.g. "123 (4,500 ha)"
    labels <- paste0(
      ids, " (",
      format(round(fires_yr$POLY_HA), big.mark = ",", trim = TRUE),
      " ha)"
    )
    
    # setNames(values, labels): the input holds the ID, the menu shows the label
    updateSelectInput(
      session, "input_fireID",
      choices  = setNames(ids, labels),
      selected = ids[1]
    )
  })
  
  # 6B: only when the button is clicked
  # eventReactive() waits for input$go, runs once per click, and stores the result
  lidar <- eventReactive(input$go, {
    
    req(input$input_fireID, input$input_year) # need both before searching
    
    withProgress(message = "Searching LidarBC...", { # progress message in the corner while the search runs
      
      fire <- get_fire(input$input_fireID, input$input_year) # Look up the chosen fire's polygon (get_fire is defined in Section 2)
      
      # Find the lidar tiles (get_lidar is defined in Section 3).
      # tryCatch turns a failure, into a notification and NULL instead of an error.
      tiles <- tryCatch(
        get_lidar(fire), 
        error = function(e) {
          showNotification(
            paste("LiDAR search failed:", conditionMessage(e)),
            type = "error", duration = NULL
          )
          NULL
        }
      )
      validate(need(!is.null(tiles) && nrow(tiles) > 0,
                    "No LidarBC tiles found for this fire.")) #message for if there are no lidar tiles found
      
      # The value of lidar(): the fire polygon and its tiles together
      list(fire = fire, tiles = tiles)
    })
  })
  
  
  # 6C: year checkboxes, built from whatever came back
  # renderUI() builds UI from the server. The checkboxes can't be written in the UI because the available years depend on which tiles came back.
  output$year_ui <- renderUI({
    yrs <- sort(unique(lidar()$tiles$year), decreasing = TRUE)
    checkboxGroupInput("years", "LiDAR acquisition years",
                       choices = yrs, selected = yrs) # all years start checked by deafault
  })
  
  
  # 6D: fast filter on the selected acquisition years
  # re-runs whenever lidar() or input$years changes, so the map, the table and the download list all use the same filtered set
  tiles_shown <- reactive({
    tl <- lidar()$tiles
    if (is.null(input$years) || length(input$years) == 0) return(tl[0, ]) # No years checked (NULL): return zero rows but keep the columns
    tl[tl$year %in% input$years, ]  # keep tiles from the checked years
  })
  
  
  # 6E: MAP
  # Redraws features whenever the search or the year boxes change, re-zooms to the fire each time
  output$map <- renderLeaflet({
    
    d  <- lidar()           # list(fire, tiles)
    t  <- tiles_shown()     # tiles from the checked years only
    bb <- st_bbox(d$fire)   # fire's extent: xmin, ymin, xmax, ymax, for zooming
    
    # Palette uses ALL years so colours don't shift when a year is unchecked
    all_years <- sort(unique(d$tiles$year))
    pal <- colorFactor("viridis", domain = all_years)
    
    # Base map: background map, the fire outline, then zoom to the fire
    m <- leaflet() %>%
      addTiles() %>%
      addPolygons(data = d$fire, color = "red", weight = 2, fillOpacity = 0.2) %>%
      fitBounds(bb[["xmin"]], bb[["ymin"]], bb[["xmax"]], bb[["ymax"]])
    
    # Only add tiles if at least one year is checked
    if (nrow(t) > 0) {
      copc_link <- ifelse( # COPC link only for tiles that have one (otherwise an empty string)
        is.na(t$copc), "",
        paste0("<br><a href='", t$copc, "' target='_blank'>Download COPC</a>")
      )
      popup <- paste0( # popup shown when a tile is clicked
        "<b>", basename(t$laz), "</b><br>",
        "Year: ", t$year, "<br>",
        "<a href='", t$laz, "' target='_blank'>Download LAZ</a>",
        copc_link
      )
      
      # color = ~pal(year): use the year column of the tiles
      m <- m %>%
        addPolygons(data = t, color = ~pal(year), weight = 1,
                    fillOpacity = 0.3, popup = popup) %>%
        addLegend("bottomright", pal = pal, values = all_years,
                  title = "Acquisition year")
    }
    
    m   # return the finished map; renderLeaflet() displays whatever this block returns
  })
  
  
  # 6F: attribute table with download links
  output$tbl <- renderDT({
    tbl <- st_drop_geometry(tiles_shown()) # a table doesn't need the shapes
    
    validate(need(nrow(tbl) > 0, "No LiDAR tiles match the selected acquisition years.")) # Show a message in place of the table if no years are checked
    
    # Build the columns to display. Links are HTML, so datatable() below needs escape = FALSE to show them as clickable links instead of raw text.
    tbl_show <- data.frame(
      Tile     = basename(tbl$laz), #file name from the full url
      Year     = tbl$year,
      Points_M = round(tbl$points / 1e6, 1), # point count in millions
      LAZ      = paste0("<a href='", tbl$laz, "' target='_blank'>download</a>"),
      COPC     = ifelse(is.na(tbl$copc), "", # blank where no COPC exists (most of the time tbh)
                        paste0("<a href='", tbl$copc, "' target='_blank'>download</a>")),
      stringsAsFactors = FALSE
    )
    
    datatable(tbl_show, escape = FALSE, rownames = FALSE,
              options = list(pageLength = 10, scrollX = TRUE))
  })
  
  
  # 6G: download a text file of LAZ URLs for the years currently shown
  # Only the tiles from the checked years are included.
  output$dl <- downloadHandler( #Shiny function for downloading stuff found/made in shiny apps
    filename = function() {
      paste0("lidar_urls_", input$input_year, "_", input$input_fireID, ".txt")
    },
    content = function(file) {
      writeLines(st_drop_geometry(tiles_shown())$laz, file) # one URL per line
    }
  )
}


# SECTION 7: LAUNCH APP

shinyApp(ui, server)