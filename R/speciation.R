# Copyright (c) 2020, ETH Zurich

#' Allopatric divergence between metapopulations
#'
#' @details At each time-step the engine groups the remaining occupied sites
#' of a species into geographic clusters (metapopulations) using dispersal
#' distances. A scalar changes divergence only between distinct clusters.
#' A one-entry matrix is treated as a scalar. In larger matrices, entry
#' \code{[i, j]} applies to pairs of sites in clusters
#' \code{i} and \code{j}. Use a zero diagonal to leave changes within a
#' metapopulation to \code{\link{get_within_cluster_divergence_factor}}.
#'
#' The two spatial updates act on one site-by-site matrix. Sites connected
#' by a chain of distances at or below \code{divergence_threshold} remain
#' in the same lineage. Each extra connected component forms one daughter.
#'
#' @param species the parent species after any within-site splits
#' @param cluster_indices geographic cluster IDs in the order of the occupied sites
#' @param space the space at the current time-step
#' @param config the simulation config
#'
#' @return A numeric increment per time-step or a cluster-by-cluster matrix
#' of increments in cluster ID order.
#' @keywords user
#' @export
get_divergence_factor <- function(species, cluster_indices, space, config) {
  stop(
    "this function documents the user function interface only, do not use it!"
  )
}

#' Parapatric divergence within a metapopulation
#'
#' @details Called once per geographic cluster with at least two sites,
#' after \code{\link{get_divergence_factor}}. Positive increments increase
#' divergence between sites. Negative increments model homogenisation.
#' Divergence cannot fall below zero. Returning \code{-1} reproduces the
#' earlier scalar decay of one unit per time-step.
#'
#' @param abundance named vector of abundances by site
#' @param traits matrix with one row per site
#' @param divergence site-by-site matrix after the cluster-level update
#' @param ecological_states matrix with one row per site, or \code{NULL} if disabled
#' @param space the space at the current time-step
#' @param config the simulation config
#'
#' @return A numeric increment per time-step or a site-by-site matrix of
#' increments in the same order as \code{divergence}.
#' @keywords user
#' @export
get_within_cluster_divergence_factor <- function(
    abundance, traits, divergence, ecological_states, space, config
) {
  stop("this function documents the user function interface only, do not use it!")
}

#' Sympatric divergence within a site
#'
#' @details Define this function together with
#' \code{\link{apply_within_site_speciation}} to enable within-site splits.
#' The engine adds the returned increment to the population's current score
#' once per time-step, with a lower bound of zero. A score strictly above
#' \code{divergence_threshold} triggers one split at that site before
#' geographic clustering. Returning a constant gives a rate independent
#' of current divergence. Use \code{divergence} to model feedback explicitly.
#'
#' @param abundance the population's abundance at the site
#' @param traits a one-row matrix of population traits
#' @param divergence the current within-site divergence score
#' @param ecological_states named vector of ecological states, or \code{NULL} if disabled
#' @param local_environment a one-row matrix of environmental values for this site
#' @param config the simulation config
#'
#' @return One numeric increment for the current time-step.
#' @keywords user
#' @export
get_within_site_divergence_factor <- function(
    abundance, traits, divergence, ecological_states, local_environment, config
) {
  stop("this function documents the user function interface only, do not use it!")
}

#' Set the outcome of a sympatric split at one site
#'
#' @details When \code{\link{get_within_site_divergence_factor}} raises
#' the score above the threshold, this function sets the two populations
#' at the focal site. Zero parent abundance lets the daughter replace that
#' population. The parent lineage survives if it still occupies another site.
#' Positive parent abundance lets the two species overlap at this site.
#'
#' Both populations start with zero within-site divergence. Only the
#' parent's remaining sites enter spatial clustering in this time-step.
#' The daughter can first speciate in the next time-step.
#'
#' @param abundance the parent population's abundance before the split
#' @param traits named vector of parent traits, including \code{dispersal}
#' @param ecological_states named vector of ecological states, or \code{NULL} if disabled
#' @param config the simulation config
#'
#' @return A list with entries \code{parent} and \code{daughter}. Each is a
#' named numeric vector containing \code{abundance}, every trait and each
#' enabled ecological state. Use positive daughter abundance.
#'
#' @examples
#' # In the config, this example divides the original abundance between species.
#' apply_within_site_speciation <- function(abundance, traits, ecological_states, config) {
#'   fraction <- config$user$daughter_fraction
#'   list(
#'     parent = c(abundance = abundance * (1 - fraction), traits, ecological_states),
#'     daughter = c(abundance = abundance * fraction, traits, ecological_states)
#'   )
#' }
#' # Starting with 10 individuals, replace the parent at this site (0 and 10)
#' # or let both populations remain (6 and 4).
#' config <- list(user = list(daughter_fraction = 1))
#' apply_within_site_speciation(10, c(dispersal = 2), NULL, config)
#' config$user$daughter_fraction <- 0.4
#' apply_within_site_speciation(10, c(dispersal = 2), NULL, config)
#' @keywords user
#' @export
apply_within_site_speciation <- function(abundance, traits, ecological_states, config) {
  stop("this function documents the user function interface only, do not use it!")
}

#' Orchestrates the speciation of any species alive in the simulation
#'
#' @param config the current config object
#' @param data the current data object
#' @param vars the current vars object
#'
#' @return an expanded species list including all newly created species
#' @noRd
loop_speciation <- function(config, data, vars) {
  if (config$gen3sis$general$verbose >= 3){
    cat(paste("entering speciation module \n"))
  }

  # Daughters first enter this loop in the next time-step.
  for (spi in seq_len(vars$n_sp)) {
    species <- data$all_species[[spi]]

    if (!length(species[["abundance"]])) {
      next
    }

    # Sympatric speciation occurs within a single site (cell). Resolve it first
    # because the split can remove the parent from one or more sites.
    if (config$flags$within_site_speciation_enabled) {
      result <- process_within_site_speciation(
        species = species,
        n_sp = vars$n_sp,
        n_new_sp_ti = vars$n_new_sp_ti,
        n_sp_added_ti = vars$n_sp_added_ti,
        ti = vars$ti,
        space = data$space,
        config = config
      )
      species <- result$species
      vars$n_new_sp_ti <- result$n_new_sp_ti
      vars$n_sp_added_ti <- result$n_sp_added_ti
      if (length(result$new_species) > 0) {
        data$all_species <- append(data$all_species, result$new_species)
        data$phy <- rbind(data$phy, result$phy_new_species)
      }
      if (!length(species[["abundance"]])) {
        data$all_species[[spi]] <- species
        next
      }
    }

    # Both spatial updates use the same dispersal-connected metapopulations.
    # Match cluster membership to the remaining parent sites in abundance order.
    species_presence <- names(species[["abundance"]])
    if (length(species_presence) == 1L) {
      cluster_indices <- 1
    } else {
      distances <- config$gen3sis$dispersal$get_dispersal_values(
        length(species_presence),
        species,
        data$space,
        config
      )

      permutation <- sample(
        1:length(species_presence),
        length(species_presence)
      )
      cluster_indices <- Tdbscan_variable(
        data$distance_matrix[
          species_presence[permutation],
          species_presence[permutation],
          drop = FALSE
        ],
        distances,
        1
      )
      cluster_indices <- cluster_indices[order(permutation)]
    }

    # Allopatric divergence accumulates between isolated metapopulations.
    # Keep the callback even for one site, as it may draw random values.
    cluster_increment <- config$gen3sis$speciation$get_divergence_factor(
      species, cluster_indices, data[["space"]], config
    )
    if (length(species_presence) == 1L) {
      # A single site has no pairs to update or spatial clusters to split.
      data$all_species[[spi]] <- species
      next
    }
    divergence_matrix <- decompress_divergence(species[["divergence"]])
    divergence_matrix <- update_divergence(
      divergence_matrix, cluster_indices, cluster_increment
    )

    # Parapatric divergence (or homogenisation) acts between sites in the same
    # metapopulation. The callback sees the matrix after the cluster update.
    if (anyDuplicated(cluster_indices) > 0L) {
      divergence_matrix <- update_within_cluster_divergence(
        divergence = divergence_matrix,
        species = species,
        species_presence = species_presence,
        cluster_indices = cluster_indices,
        space = data[["space"]],
        config = config
      )
    }

    # Self-distance must be zero, including for a one-site metapopulation.
    # Within-site divergence is a separate score for each occupied site.
    diag(divergence_matrix) <- 0
    divergence <- compress_divergence(divergence_matrix)
    divergence[["within_site"]] <- species[["divergence"]][["within_site"]][
      names(divergence[["index"]])
    ]
    species[["divergence"]] <- divergence

    # Split once using both spatial updates. Sites connected by a chain of
    # distances at or below the threshold stay in the same lineage.
    compressed_clusters <- Tdbscan(
      divergence$compressed_matrix,
      config$gen3sis$speciation$divergence_threshold,
      1
    )
    genetic_clusters <- compressed_clusters[divergence$index]
    n_new_sp <- max(genetic_clusters) - 1

    # update count of new species at this time-step
    vars$n_new_sp_ti <- vars$n_new_sp_ti + n_new_sp

    if (n_new_sp > 0) {
      if (config$gen3sis$general$verbose >= 3) {
        cat(n_new_sp, "new species from spatial divergence\n")
      }

      # Cluster 1 keeps the parent ID. Assign new IDs after any local daughters.
      daughter_ids <- vars$n_sp + vars$n_sp_added_ti + seq_len(n_new_sp)
      data$phy <- rbind(
        data$phy,
        data.frame(
          "Ancestor" = rep(spi, n_new_sp),
          "Descendent" = daughter_ids,
          "Speciation.Time" = rep(vars$ti, n_new_sp),
          "Extinction.Time" = rep(vars$ti, n_new_sp),
          "Speciation.Type" = rep("Genetic", n_new_sp)
        )
      )

      # Each daughter and the parent take their own subset of the same matrix.
      daughters <- vector("list", n_new_sp)
      for (i in seq_along(daughter_ids)) {
        daughters[[i]] <- create_species_from_existing(
          parent_species = species,
          new_id = daughter_ids[i],
          new_cells = species_presence[genetic_clusters == (i + 1L)],
          config = config
        )
      }
      data$all_species <- append(data$all_species, daughters)
      species <- limit_species_to_cells(species, species_presence[genetic_clusters == 1])
      vars$n_sp_added_ti <- vars$n_sp_added_ti + n_new_sp
    } # end of creating new species

    data$all_species[[spi]] <- species
  } # end loop over existing species
  if (config$gen3sis$general$verbose >= 3) {
    cat(paste("exiting speciation module \n"))
  }
  if (config$gen3sis$general$verbose >= 3 && vars$n_sp_added_ti > 0) {
    cat(paste(vars$n_sp_added_ti, "new species created \n"))
  }
  return(list(config = config, data = data, vars = vars))
}


#' Updates a given divergence matrix
#'
#' @param divergence a divergence matrix
#' @param cluster_indices a cluster index
#' @param ifactor the divergence factor by which the clusters distances are to be increased
#'
#' @return an updated divergence matrix
#' @noRd
update_divergence <- function(divergence, cluster_indices, ifactor) {
  if (length(ifactor) == 1L) {
    # A scalar has no effect when every site belongs to one metapopulation.
    if (any(cluster_indices != cluster_indices[1L])) {
      between_clusters <- outer(cluster_indices, cluster_indices, "!=")
      divergence[between_clusters] <- divergence[between_clusters] + ifactor
    }
  } else {
    # A cluster-level diagonal can also affect distinct sites in that cluster.
    divergence <- divergence + ifactor[cluster_indices, cluster_indices]
  }

  divergence[divergence < 0] <- 0
  return(divergence)
}

#' Updates a given divergence matrix according to within cluster divergence
#'
#' @param divergence a divergence matrix
#' @param species the species of the current time step
#' @param species_presence character vector of the current occupied sites by the species
#' @param cluster_indices an index vector indicating the cluster every occupied site is part of
#' @param space the space of the current time step
#' @param config the current config object
#'
#' @return an updated divergence matrix
#' @noRd
update_within_cluster_divergence <- function(
    divergence,
    species,
    species_presence,
    cluster_indices,
    space,
    config
) {

  ecological_states <- if (config$flags$ecological_states_enabled) {
    species[["ecological_states"]]
  }
  for (cluster in unique(cluster_indices)) {
    cluster_cells <- species_presence[cluster_indices == cluster]
    if (length(cluster_cells) < 2L) {
      next
    }

    cluster_divergence <- divergence[cluster_cells, cluster_cells, drop = FALSE]

    divergence_update <- config$gen3sis$speciation$
      get_within_cluster_divergence_factor(
        abundance = species$abundance[cluster_cells],
        traits = species$traits[cluster_cells, , drop = FALSE],
        divergence = cluster_divergence,
        ecological_states = ecological_states[cluster_cells, , drop = FALSE],
        space = space,
        config = config
      )

    cluster_divergence <- cluster_divergence + divergence_update
    cluster_divergence[cluster_divergence < 0] <- 0

    divergence[cluster_cells, cluster_cells] <- cluster_divergence
  }

  return(divergence)
}


# Both within-site callbacks need a named vector, even for a single state.
get_site_ecological_states <- function(species, site) {
  states <- species[["ecological_states"]]
  if (is.null(states)) {
    return(NULL)
  }
  stats::setNames(states[site, ], colnames(states))
}

#' Updates within-site divergence according to the divergence update
#'
#' @param divergence a vector of within-site divergence per population
#' @param species the species of the current time step
#' @param space the space of the current time step
#' @param config the current config object
#'
#' @return an updated within-site divergence vector
#' @noRd
update_within_site_divergence <- function(divergence, species, space, config) {
  divergence <- divergence + vapply(names(divergence), function(i) {
    config$gen3sis$speciation$
      get_within_site_divergence_factor(
        abundance = species$abundance[i],
        traits = species$traits[i, , drop = FALSE],
        divergence = divergence[i],
        ecological_states = get_site_ecological_states(species, i),
        local_environment = space$environment[i, , drop = FALSE],
        config = config
      )
  }, numeric(1))
  divergence[divergence < 0] <- 0

  return(divergence)
}


#' Orchestrates within-site speciation
#'
#' Only species that existed at the start of the current time step are
#' evaluated. Species created by spatial or within-site speciation during
#' this time step are not evaluated again.
#'
#' @param species current focal species object
#' @param n_sp current vars$n_sp counter
#' @param n_new_sp_ti current vars$n_new_sp_ti counter
#' @param n_sp_added_ti current vars$n_sp_added_ti counter
#' @param ti current time step
#' @param space current space object
#' @param config current config object
#'
#' @return the updated parent, daughters, phylogeny rows and species counts
#' @noRd
process_within_site_speciation <- function(species, n_sp, n_new_sp_ti, n_sp_added_ti, ti, space, config) {

  species$divergence$within_site <- update_within_site_divergence(
    divergence = species$divergence$within_site,
    species = species,
    space = space,
    config = config
  )

  sites <- names(species$divergence$within_site)[
    species$divergence$within_site > config$gen3sis$speciation$divergence_threshold
  ]

  if (!length(sites)) {
    return(list(
      species = species, new_species = list(), phy_new_species = NULL,
      n_new_sp_ti = n_new_sp_ti, n_sp_added_ti = n_sp_added_ti
    ))
  }

  # Each site above the threshold produces one daughter, in site order.
  trait_names <- colnames(species$traits)
  ecological_state_names <- colnames(species$ecological_states)
  daughter_ids <- n_sp + n_sp_added_ti + seq_along(sites)
  new_species <- vector("list", length(sites))

  for (i in seq_along(sites)) {
    site <- sites[i]
    split <- config$gen3sis$speciation$apply_within_site_speciation(
      abundance = as.numeric(species$abundance[site]),
      traits = stats::setNames(species$traits[site, ], trait_names),
      ecological_states = get_site_ecological_states(species, site),
      config = config
    )

    species$abundance[site] <- split$parent["abundance"]
    species$traits[site, ] <- split$parent[trait_names]
    if (config$flags$ecological_states_enabled) {
      species$ecological_states[site, ] <- split$parent[ecological_state_names]
    }

    # Both populations start with zero within-site divergence after the split.
    species$divergence$within_site[site] <- 0
    new_species[[i]] <- create_species_within_site(
      parent_species = species,
      new_id = daughter_ids[i],
      site = site,
      daughter_abundance = split$daughter["abundance"],
      daughter_traits = split$daughter[trait_names],
      daughter_ecological_states = split$daughter[ecological_state_names],
      config = config
    )
  }

  # Zero parent abundance means local replacement. Positive abundance allows
  # overlap. Only losing the last occupied site ends the parent lineage.
  species <- limit_species_to_cells(
    species,
    names(species$abundance)[species$abundance > 0]
  )

  phy_new_species <- data.frame(
    Ancestor = species$id,
    Descendent = daughter_ids,
    Speciation.Time = ti,
    Extinction.Time = ti,
    Speciation.Type = "Sympatric"
  )
  list(
    species = species,
    new_species = new_species,
    phy_new_species = phy_new_species,
    n_new_sp_ti = n_new_sp_ti + length(sites),
    n_sp_added_ti = n_sp_added_ti + length(sites)
  )
}

#' Updates the total number of species
#'
#' @param config the current config object
#' @param data the current data list
#' @param vars the current vars list
#'
#' @return the updated vals list
#' @noRd
update1.n_sp.all_geo_sp_ti <- function(config, data, vars) {
  # update number of species
  vars$n_sp <- vars$n_sp + vars$n_sp_added_ti
  return(list(config = config, data = data, vars = vars))
}


#' Updates the total number of species alive
#'
#' @param config the current config object
#' @param data the current data list
#' @param vars the current vars list
#'
#' @return the updated vals list
#' @noRd
update2.n_sp_alive.geo_sp_ti <- function(config, data, vars) {
  # update number of species alive
  vars$n_sp_alive <- sum(sapply(data$all_species, function(sp) {
    ifelse(length(sp[["abundance"]]), 1, 0)
  }))
  return(list(config = config, data = data, vars = vars))
}
