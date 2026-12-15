# Copyright (c) 2020, ETH Zurich

#---------------------------------------------------#
##########        Internal functions        #########
#---------------------------------------------------#

#' selects the habitable cells from the input
#' @details a leftover from when the habitable cells were intended to be changed in the fly
#'
#' @param what the input to be subset
#'
#' @return a boolean vector indicating which inputs are habitable
#' @noRd
select_habitable_hab <- function(what) {
  # what should be a string! NA`s are considered unsuitable
  # selected <- eval(parse(text = paste(what, condition, "& !is.na(", what, ")")))
  selected <- !is.na(what)
  return(selected)
}


#' calculate the richness of a list of species over a given space
#'
#' @param species_list a list of species to include in the richness calculations
#' @param space the space to calculate the richness over
#'
#' @return a vector with the richness for every cell in the input space
#' @keywords support
#' @example inst/examples/get_geo_richness_help.R
#' @seealso \code{\link{plot_richness}}
#' @export
get_geo_richness <- function(species_list, space) {
  cell_names <- rownames(space[["coordinates"]])
  presences <- sapply(
    species_list,
    function(sp, cell_names) {
      cell_names %in% names(sp[["abundance"]])
    },
    cell_names
  )
  richness <- rowSums(presences)
  names(richness) <- cell_names
  return(richness)
}


#' calculate the individual average traits for all given species
#' currently deprecated
# @param species_list a list
#'
# @return a matrix filled with average traits vs all species
# @noRd
#get_eco_by_sp <- function(species_list) {
#  averages <- t(sapply(species_list, function(sp) {colMeans(sp[["traits"]])} ))
#  return(invisible(averages))
#}

#' saves the current phylogeny in nex format(?)
#'
#' @param phy the phylogeny up to this point
#' @param label a lable
#' @param output_file the file path and name to store the result
#'
#' @importFrom stringr str_replace str_extract
#' @importFrom utils write.table
#' @noRd
write_nex <- function(phy, label = "sp", output_file) {
  #    phy <- sgen3sis$phy  phy <- duplo  phy <- simples
  val <- dynGet("val")

  #check if we start with more than one ancestor, i.e. more than one root.
  rootphy <- phy$Speciation.Type == "ROOT"

  if (sum(rootphy) > 1) {
    phy$Ancestor[rootphy] <- 0
    phy$Speciation.Type <- as.character(phy$Speciation.Type)
    phy$Speciation.Type[rootphy] <- "COMB"
    addroot <- c(
      "0",
      "0",
      phy$Speciation.Time[1],
      val$vars$end_timestep - 1,
      "ROOT"
    )
    names(addroot) <- colnames(phy)
    phy <- rbind(addroot, phy)
    phy$Ancestor <- as.integer(phy$Ancestor)
    phy$Descendent <- as.integer(phy$Descendent)
    phy[, c("Ancestor", "Descendent")] <- phy[, c("Ancestor", "Descendent")] + 1
    phy$Ancestor <- as.integer(phy$Ancestor)
    phy$Descendent <- as.integer(phy$Descendent)
    phy$Speciation.Time <- as.integer(phy$Speciation.Time)
    phy$Extinction.Time <- as.numeric(phy$Extinction.Time)
    phy$Speciation.Type <- as.factor(phy$Speciation.Type)
  }

  #remove root
  phy_no_root <- phy[-1, , drop = FALSE]

  if (nrow(phy_no_root) == 0) {
    #following TreeSimGM and TreeSim convertion
    if (phy[1, "Extinction.Time"] == val$vars$end_timestep - 1) {
      String_final <- "1" # tree with only root
    } else {
      String_final <- "0" # tree with only root that got extinct
    }
  } else {
    Ancestral <- phy_no_root[, "Ancestor"]
    Derived <- phy_no_root[, "Descendent"]

    #Time calibrated tree
    root <- phy[phy$Speciation.Type == "ROOT", "Speciation.Time"]

    String <- paste0(label, "1:", root)
    Age <- c(root, phy_no_root[, "Speciation.Time"])
    #Age_new<-Age
    #unique(phy$Ancestor)

    Ancestral_age <- phy[unique(phy$Ancestor), "Speciation.Time"]
    names(Ancestral_age) <- phy[!duplicated(phy$Ancestor), "Ancestor"]

    Extinction <- c(0, phy_no_root[, "Extinction.Time"])

    for (i in 1:(max(phy_no_root[, "Descendent"]))) {
      String <- str_replace(
        String,
        paste(
          label,
          Ancestral[i],
          ":",
          Ancestral_age[toString(Ancestral[i])],
          sep = ""
        ),
        paste(
          "(",
          label,
          Ancestral[i],
          ":",
          Age[i + 1],
          ",",
          label,
          Derived[i],
          ":",
          Age[i + 1],
          "):",
          Ancestral_age[toString(Ancestral[i])] - Age[i + 1],
          sep = ""
        )
      )

      Ancestral_age[toString(Ancestral[i])] <- Age[i + 1]
      # print("-------")
      # print(String)
    }
    #adding ext times!
    extsps <- phy[phy$Extinction.Time > 0, c("Descendent", "Extinction.Time")]
    if (nrow(extsps) > 0) {
      for (i in 1:nrow(extsps)) {
        spi <- paste0(label, extsps$Descendent[i], ":")
        # print("-------")
        # print(spi)
        splited <- strsplit(String, spi)[[1]]
        oldnumb <- str_extract(splited[2], "\\-*\\d+\\.*\\d*")
        newnumb <- as.numeric(oldnumb) - extsps$Extinction.Time[i]
        #newnumb <- extsps$Extinction.Time[i]
        splited[2] <- sub(oldnumb, newnumb, splited[2])
        String <- paste0(splited[1], spi, splited[2])
      }
    }

    String_final <- paste("Tree tree = ", String, ";", sep = "")
    String_final <- (paste(
      "#NEXUS",
      "begin trees;",
      String_final,
      "end;",
      "[!Tree generated with the gen3sis R package, following convention of TreeSim and TreeSimGM r-packages]",
      sep = "\n"
    ))
  } #end test if there is a tree

  write.table(
    String_final,
    output_file,
    quote = FALSE,
    row.names = FALSE,
    col.names = FALSE
  )

  #read phylo
  # t <- read.nexus(file.path(output_location, "phy.nex"))
  # plot(t)
}

#' Convert time units
#'
#' @param x numeric. The numerical value in "from" unit
#' @param from character. The unit to convert from
#' @param to character. The unit to convert to
#'
#' @returns The numerical values in "to" unit
#' @noRd
conv_unit <- function(x, from, to) {
  if (from == to) return(x)
  exponents <- c(yr = 0, kyr = 3, Myr = 6, Gyr = 9)
  factor <- 10^(exponents[from] - exponents[to])
  return(x * factor[[1]])
}

# Unit conversion and writing column labels can both round a date.
# Scale the tolerance with the dates, then cap it at a quarter of one
# interval so the matching ranges of neighbouring dates never overlap.
time_tolerance <- function(duration) {
  scale <- max(abs(c(duration$from, duration$to, duration$by)))
  min(32 * .Machine$double.eps * scale, duration$by / 4)
}

#' Resolve config times in the unit used by the spaces
#'
#' @param config_duration Requested bounds and increment, possibly missing.
#' @param space_duration Temporal extent and resolution of the spaces.
#' @return The resolved duration in the spaces' unit.
#' @noRd
check_time_match <- function(config_duration, space_duration) {
  if (xor(config_duration$unit == "timestep", space_duration$unit == "timestep")) {
    stop("If duration$unit is 'timestep' in either config or spaces, it must be 'timestep' in the other as well.")
  }

  # Convert only explicit config values into the spaces' unit. With
  # by = NA, a 1 kyr interval in the spaces means 0.001 Myr in the config.
  duration <- space_duration
  for (field in c("from", "to", "by")) {
    value <- config_duration[[field]]
    if (length(value) != 1L || is.nan(value) ||
        (!is.na(value) && (!is.numeric(value) || !is.finite(value)))) {
      stop("Config's duration$", field, " must be a finite number or NA.")
    }
    if (!is.na(value)) {
      duration[[field]] <- conv_unit(value, config_duration$unit, space_duration$unit)
    }
  }

  if (duration$by <= 0) {
    stop("Config's duration$by must be positive.")
  }
  if (config_duration$unit != space_duration$unit) {
    warning("Config times are converted from ", config_duration$unit,
            " to ", space_duration$unit, " to match the spaces.")
  }

  # Converting 700 kyr to Myr can yield a value just above an inherited 0.7.
  tolerance <- time_tolerance(space_duration)
  if (duration$from < space_duration$from - tolerance ||
      duration$to > space_duration$to + tolerance ||
      duration$from - duration$to > tolerance) {
    stop("Config's temporal resolution is out of bounds. Check config's duration.")
  }

  if (duration$by < space_duration$by - tolerance) {
    stop("Config's duration$by must be at least as large as the spaces' duration$by.")
  }
  if (duration$by > space_duration$by + tolerance) {
    warning("Each simulation step spans ", duration$by / space_duration$by,
            " space intervals. Process rates are not rescaled automatically.")
  }

  return(duration)
}