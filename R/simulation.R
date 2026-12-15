# Copyright (c) 2020, ETH Zurich

#---------------------------------------#
######## START OF INITIALIZATION ########
#---------------------------------------#

#' Initializes the space inputs
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
setup_inputs <- function(config, data, vars) {
  data[["inputs"]] <- list()
  spaces_rds <- readRDS(file.path(config$directories$input, "spaces.rds"))
  check_spaces(spaces_rds)
  spaces <- spaces_rds$env # TODO correct cascade of names... attention to s i.e. space is contained in spaces
  space_names <- names(spaces)

  # environmental matrices
  environments <- list()
  for (name in space_names) {
    tmp <- as.matrix(spaces[[name]][, -c(1:2)])
    # scaling
    if (
      name %in%
        names(config[["gen3sis"]][["general"]][["environmental_ranges"]])
    ) {
      range <- config[["gen3sis"]][["general"]][["environmental_ranges"]][[
        name
      ]]
      if (any(is.na(range))) {
        r_min <- min(tmp, na.rm = TRUE)
        r_max <- max(tmp, na.rm = TRUE)
        range <- c(r_min, r_max)
      } else {
        range <- range
      }
      tmp <- (tmp - range[1]) / (range[2] - range[1])
    } else {
      # not in list, do not scale
    }
    environments[[name]] <- as.matrix(tmp)
  }
  # environments
  data[["inputs"]][["environments"]] <- environments
  # time-steps
  data[["inputs"]][["timesteps"]] <- colnames(environments[[1]])
  # coordinates
  data[["inputs"]][["coordinates"]] <- as.matrix(spaces[[1]][, 1:2])
  # type
  data[["inputs"]][["type"]] <- spaces_rds$meta$type
  # type_spec_res
  data[["inputs"]][["type_spec_res"]] <- spaces_rds$meta$type_spec$res
  # extent
  data[["inputs"]][["extent"]] <- spaces_rds$meta$area$extent
  # geodynamc
  data[["inputs"]][["geodynamic"]] <- spaces_rds$meta$geodynamic
  # duration
  data[["inputs"]][["duration"]] <- spaces_rds$meta$duration

  return(list(config = config, data = data, vars = vars))
}

#' Initializes the time-step-variables and flags
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
setup_variables <- function(config, data, vars) {
  space_duration <- data$inputs$duration
  requested <- config$gen3sis$general$duration
  duration <- check_time_match(requested, space_duration)

  # Callbacks and saved parameters use the config's unit. Keep the requested
  # end bound even when the last scheduled time falls short of it.
  for (field in c("from", "to", "by")) {
    if (is.na(requested[[field]])) {
      config$gen3sis$general$duration[[field]] <- conv_unit(
        duration[[field]], duration$unit, requested$unit
      )
    }
  }

  # Count complete intervals after the start. From -5 to 0 by 2, we get
  # two intervals and three dates (-5, -3, -1). Even a window shorter
  # than one interval includes its starting date.
  tolerance <- time_tolerance(space_duration)
  n_intervals <- floor((duration$to - duration$from + tolerance) / duration$by)
  times <- duration$from + seq.int(0, n_intervals) * duration$by
  available <- get_space_times(data$inputs$timesteps, duration$unit)

  # A label for zero can read "5.55e-17Myr". Adding the tolerance lets
  # findInterval() see a label just above the requested date. Check the
  # distance too, or a missing date could silently use an older environment.
  positions <- findInterval(times + tolerance, available)
  positions[positions == 0L] <- NA_integer_
  missing <- is.na(positions) | abs(available[positions] - times) > tolerance
  if (any(missing)) {
    stop("No space is available at the scheduled time ",
         times[which(missing)[1L]], " ", duration$unit, ". Check the config's duration.")
  }

  # The latest space has index zero. Subsetting preserves the original
  # indices used by distance files, observers and saved simulation states.
  vars$steps <- length(available) - positions
  vars$start_timestep <- vars$steps[1L]
  vars$end_timestep <- vars$steps[length(vars$steps)]
  vars$ti <- vars$start_timestep
  vars$flag <- "OK"

  return(list(config = config, data = data, vars = vars))
}

get_space_times <- function(labels, unit) {
  if (!length(labels) || anyNA(labels) || !all(endsWith(labels, unit))) {
    stop("Space time labels must end with the duration unit '", unit, "'.")
  }
  times <- suppressWarnings(as.numeric(substr(labels, 1L, nchar(labels) - nchar(unit))))
  if (any(!is.finite(times)) || is.unsorted(times, strictly = TRUE)) {
    stop("Space times must be finite and in strictly increasing order.")
  }
  times
}

# Report the schedule in effect after any restart. An early stop later in
# the simulation has its own cause and does not change this schedule.
report_simulation_times <- function(steps, inputs, duration) {
  if (!length(steps)) return(invisible(NULL))

  labels <- inputs$timesteps
  unit <- inputs$duration$unit
  tolerance <- time_tolerance(inputs$duration)
  # Show numerical noise around zero as zero. The original labels still
  # identify the space columns and remain available to observers.
  label_at <- function(index) {
    label <- labels[length(labels) - index]
    if (abs(get_space_times(label, unit)) <= tolerance) paste0("0", unit) else label
  }
  start <- steps[1L]
  end <- steps[length(steps)]
  last_label <- label_at(end)
  message("Simulation will start at time-step ", start, " (", label_at(start),
          ") and end at time-step ", end, " (", last_label, ")")

  bound <- conv_unit(duration$to, duration$unit, unit)
  last <- get_space_times(last_label, unit)
  if (abs(last - bound) <= tolerance) return(invisible(NULL))

  format_time <- function(value) {
    if (duration$unit == "timestep") as.character(value) else paste(value, duration$unit)
  }
  target <- format_time(duration$to)
  final <- format_time(conv_unit(last, unit, duration$unit))
  # A different step size can only help if the spaces contain the end date.
  if (any(abs(get_space_times(labels, unit) - bound) <= tolerance)) {
    message("The requested end time (to = ", target, ") is not reached from ",
            format_time(duration$from), " in steps of ", format_time(duration$by),
            ". The last scheduled time is ", final, ". To include ", target,
            ", choose a step size that lands on it.")
  } else {
    message("The requested end time (to = ", target, ") is unavailable in the spaces. ",
            "The last scheduled time is ", final, ".")
  }
}


#' Calls the creation for the initial species and prepares further data storage
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#'
#' @importFrom grDevices pdf dev.off
#' @importFrom graphics par
#' @noRd
init_attribute_ancestor_distribution <- function(config, data, vars) {
  #oldpar <- par(no.readonly = TRUE)
  #on.exit(par(oldpar))
  all_species <- config$gen3sis$initialization$create_ancestor_species(
    data$space,
    config
  )
  for (i in 1:length(all_species)) {
    force(i)
    all_species[[i]][["id"]] <- as.character(i)
  }

  data$all_species <- all_species

  # #plot starting_richness
  # grDevices::pdf(file=file.path(config$directories$output, "starting_richness.pdf"), width=10, height=6)
  # par(mfrow=c(1,1))
  # plot_richness(all_species, data$space)
  # grDevices::dev.off()
  #
  # #plot starting_ranges
  # grDevices::pdf(file=file.path(config$directories$output, "starting_ranges.pdf"), width=10, height=6)
  # par(mfrow=c(1,1))
  # plot_ranges(all_species, data$space)
  # grDevices::dev.off()

  # par(mfrow=c(1,2))
  # plot_richness(all_species, data$space)
  # plot_ranges(all_species, data$space)

  # n_sp <- ncol(geo_sp_ti)
  n_sp <- length(data$all_species)
  vars$n_sp <- n_sp
  vars$n_sp_alive <- n_sp

  data$phy <- data.frame(
    "Ancestor" = rep(1, n_sp), # c(1:n_sp),
    "Descendent" = c(1:n_sp),
    "Speciation.Time" = vars$start_timestep,
    "Extinction.Time" = rep(vars$start_timestep, n_sp),
    "Speciation.Type" = c("ROOT", rep("GENETIC", n_sp - 1)) # "ROOT"
  )
  
  return(list(config = config, data = data, vars = vars))
}


#' Prepares summary statistics to be accumulated in the simulation (e.g. geo_richness object)
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
init_simulation <- function(config, data, vars) {
  # internal variables
  steps <- vars$steps

  # create matrix for turnover
  data$turnover <- matrix(
    NA,
    ncol = 3,
    nrow = length(steps),
    dimnames = list(steps, c("n_new_sp_ti", "n_ext_sp_ti", "n_sp_alive"))
  )

  #..... add the first turnover at t0 (t_start)....
  data$turnover[1, ] <- c(vars$n_sp, 0, vars$n_sp)

  # create matrix for geographic total species richness geo_richness
  geo_richness <- matrix(
    NA,
    nrow = nrow(data[["inputs"]][["coordinates"]]),
    ncol = length(steps) + 2
  )
  geo_richness[, 1:2] <- data[["inputs"]][["coordinates"]]
  colnames(geo_richness) <- c(
    colnames(data[["inputs"]][["coordinates"]]),
    steps
  )
  rownames(geo_richness) <- rownames(data[["inputs"]][["coordinates"]])
  #..... add the first species distribution at t0 (t_start)....
  geo_richness[
    rownames(data[["space"]][["coordinates"]]),
    #as.character(config$gen3sis$general$duration$from)
    as.character(vars$start_timestep)
  ] <- get_geo_richness(data$all_species, data[["space"]])

  data$geo_richness <- geo_richness

  return(list(config = config, data = data, vars = vars))
}

#---------------------------------------#
######## END OF INITIALIZATION ########
#---------------------------------------#

#----------------------------------#
######## START OF LOOP BODY ########
#----------------------------------#

#-------------------------#
######## -> LOOP SETUP #######
#-------------------------#

#' Prepares the space for the current time step
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
setup_space <- function(config, data, vars) {
  n_total_steps <- length(data[["inputs"]][["timesteps"]])
  total_steps_zerobase <- (n_total_steps - 1):0
  index <- which(total_steps_zerobase == vars$ti) #gen3sis v1 : vars$ti + 1
  habitable_cells <- data$inputs$environments[[1]][, index, drop = FALSE]
  habitable_cells <- habitable_cells[
    which(!is.na(habitable_cells)),
    ,
    drop = FALSE
  ]
  habitable_cells <- rownames(habitable_cells)
  envir <- do.call(
    cbind,
    lapply(data$inputs$environments, "[", habitable_cells, index, drop = FALSE)
  )
  colnames(envir) <- names(data[["inputs"]][["environments"]])
  space <- create_space(
    id = vars$ti,
    environment = envir,
    coordinates = data[["inputs"]][["coordinates"]][habitable_cells, ],
    timestep = data[["inputs"]][["timesteps"]][index],
    extent = data[["inputs"]][["extent"]],
    duration = data[["inputs"]][["duration"]],
    geodynamic = data[["inputs"]][["geodynamic"]],
    type = data[["inputs"]][["type"]],
    type_spec_res = data[["inputs"]][["type_spec_res"]]
  )

  data[["space"]] <- space

  return(list(config = config, data = data, vars = vars))
}


#' Iterates over all species and calls
#' limit_species_to_cells to restrict them to the currently habitable cells
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
restrict_species <- function(config, data, vars) {
  points_coordinates <- data[["space"]][["coordinates"]]
  if (is.vector(points_coordinates)) {
    points_coordinates <- matrix(points_coordinates, nrow = 1)
    colnames(points_coordinates) <- names(data[["space"]][["coordinates"]])
    rownames(points_coordinates) <- "1"
  }
  data$all_species <- lapply(
    data$all_species,
    limit_species_to_cells,
    rownames(points_coordinates)
  )
  return(list(config = config, data = data, vars = vars))
}


#' Loads and prepares the distance matrix for the current time step
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
loop_setup_geo_dist_m_ti <- function(config, data, vars) {
  # loading geo_dist_m_ti that is the internal distance matrices
  #load(paste0(config$directories$input,"/geo_dist_m/geo_dist_m_ti/geo_dist_m_ti_t_", vars$ti, ".RData"))
  geo_dist_m_ti <- readRDS(
    file = file.path(
      config$directories$input,
      "distance_matrices",
      paste0("geo_dist_m_ti_t_", vars$ti, ".rds")
    )
  )

  cell_names <- rownames(data$space[["coordinates"]])
  rownames(geo_dist_m_ti) <- cell_names
  colnames(geo_dist_m_ti) <- cell_names

  data$geo_dist_m_ti <- geo_dist_m_ti
  return(list(config = config, data = data, vars = vars))
}


#' Load or calculates the distance matrix used for clustering and dispersal
#'
#' @details If a full matrix is found in input/distance_matrices it will be used. Otherwise the local distances
#' are loaded from the distance_neighbours directory are loaded and a distance_matrix is internally calculated
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
setup_distance_matrix <- function(config, data, vars) {
  if (data$space$geodynamic) {
    tiis <- vars$ti
  } else {
    # in case of static spaces, the distance matrix is always the same
    tiis <- 0
  }
  matrix_file <- file.path(
    config$directories$input,
    "distances_full",
    paste0("distances_full_", tiis, ".rds")
  )
  if (base::file.exists(matrix_file)) {
    distance_matrix <- readRDS(file = matrix_file)
  } else {
    neighbour_file <- file.path(
      config$directories$input,
      "distances_local",
      paste0("distances_local_", tiis, ".rds")
    )
    distance_neighbours <- readRDS(neighbour_file)

    habitable_cells <- as.integer(rownames(data$space$coordinates))
    num_cells <- nrow(distance_neighbours)
    distance_matrix <- get_distance_matrix(
      habitable_cells,
      num_cells,
      distance_neighbours@p,
      distance_neighbours@i,
      distance_neighbours@x,
      config$gen3sis$dispersal$max_dispersal
    )
  }

  data$distance_matrix <- distance_matrix

  return(list(config = config, data = data, vars = vars))
}

#-------------------------------------------#
######## -> UPDATE Extinction Times  #######
#-------------------------------------------#
#' Updates the extinction times
#'
#' @param config the current config
#' @param data the current data
#' @param vars The current simulation variables, including this census index.
#' @param previous_ti Index of the preceding simulated time-step, or the
#'   starting index on the first iteration.
#'
#' @return the general vals(config, data, vars) list
#' @noRd
update_extinction_times <- function(config, data, vars, previous_ti) {
  for (sp in data$all_species) {
    id <- as.integer(sp[["id"]])
    if (length(sp[["abundance"]])) {
      # Living lineages carry the index immediately below the current one.
      data$phy$Extinction.Time[id] <- vars$ti - 1
    } else if (data$phy$Extinction.Time[id] == previous_ti - 1) {
      # A survivor at index 6 carries 5. If the next census is at 4 and
      # the lineage has disappeared, record 4 as its first absence.
      # Earlier extinctions no longer carry the previous survivor marker.
      data$phy$Extinction.Time[id] <- vars$ti
    }
  }
  return(list(config = config, data = data, vars = vars))
}

#--------------------------------#
######## END OF LOOP BODY ########
#--------------------------------#

#' Updates the phylogeny with the survival and extinctions from the current time step
#'
#' @param config the current config
#' @param data the current data
#' @param vars the current vars
#'
#' @return the general vals(config, data, vars) list
#' @noRd
update.phylo <- function(config, data, vars) {
  # update  phylo with the survive info
  # add MRCA to the levels of Speciation.Type
  levels(data$phy$Speciation.Type) <- c(levels(data$phy$Speciation.Type))
  # bind extinction information
  #data$phy <- cbind(data$phy[,c(1,2,3)], Extinction.Time=vars$ext, Speciation.Type=data$phy[,4])
  data$phy$Ancestor <- as.integer(data$phy$Ancestor)
  data$phy$Descendent <- as.integer(data$phy$Descendent)
  data$phy$Speciation.Time <- as.integer(data$phy$Speciation.Time)
  # end update phy
  return(list(config = config, data = data, vars = vars))
}
