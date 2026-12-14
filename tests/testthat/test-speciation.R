# One ancestor, two sites, two time-steps. Darwin had to travel farther.
# Each entry in increment puts the parent at one site and sets the local
# divergence gain per time-step. A score above 1 triggers a split.
run_speciation_case <- function(increment = c(2, 0), parent_abundance = 0,
                                connected = FALSE, between = 0, within = 0,
                                with_state = FALSE) {
  path <- withr::local_tempdir()
  sites <- c("1", "2")
  env <- cbind(x = 1:2, y = 1:2, "-1Myr" = 1, "0Myr" = 2)
  rownames(env) <- sites
  space <- create_spaces(
    env = list(temp = env), type = "points", geodynamic = FALSE,
    duration = list(from = -1, to = 0, by = 1, unit = "Myr")
  )
  saveRDS(space, file.path(path, "spaces.rds"))
  dir.create(file.path(path, "distances_full"))
  # The sites are one unit apart. With connected = TRUE, dispersal just
  # reaches the neighbour, so the two sites form one metapopulation.
  distances <- matrix(c(0, 1, 1, 0), 2, dimnames = list(sites, sites))
  saveRDS(distances, file.path(path, "distances_full", "distances_full_0.rds"))

  config <- create_input_config(system.file(
    "extdata", "TestConfigs", "TestConfig.R", package = "gen3sis2"
  ))
  # Record the order of the callbacks until the first end-of-step observer.
  # On the next time-step, daughters can enter the speciation loop too.
  first <- new.env(parent = emptyenv())
  first$events <- character()
  record <- function(event) {
    if (is.null(first$vars)) first$events <- c(first$events, event)
  }
  g <- config$gen3sis
  g$general$duration <- list(from = NA, to = NA, by = 1, unit = "Myr")
  g$general$trait_names <- c("trigger", "dispersal")
  g$general$end_of_timestep_observer <- function(data, vars, config) {
    if (is.null(first$vars)) {
      first$vars <- vars
      first$species <- data$all_species
      first$phy <- data$phy
    }
  }
  g$initialization$initial_abundance <- 10
  g$initialization$initial_ecological_state <- if (with_state) c(food = 1) else NA
  g$initialization$create_ancestor_species <- function(space, config) {
    parent <- create_species(sites[seq_along(increment)], config)
    parent$traits[, "trigger"] <- increment
    parent$traits[, "dispersal"] <- 0
    if (with_state) parent$ecological_states[, "food"] <- 1
    list(parent)
  }
  g$speciation$divergence_threshold <- 1
  # Sympatric speciation happens within a site, before geographic clustering.
  # In this helper, parent_abundance = NULL leaves both callbacks out.
  # Zero lets the daughter replace the parent at this site. A positive
  # value lets the two species share it.
  if (!is.null(parent_abundance)) {
    g$speciation$get_within_site_divergence_factor <- function(traits, ecological_states, ...) {
      record("site")
      rate <- if (with_state) ecological_states[["food"]] else 1
      rate * traits[1, "trigger"]
    }
    g$speciation$apply_within_site_speciation <- function(abundance, traits, ecological_states, ...) {
      record("split")
      # Give both populations a break. Clearing the trigger keeps the same
      # site from producing another round of daughters on the next step.
      traits["trigger"] <- 0
      list(
        parent = c(abundance = parent_abundance, traits, ecological_states),
        daughter = c(abundance = abundance - parent_abundance, traits, ecological_states)
      )
    }
  }
  # Allopatric divergence acts between isolated metapopulations.
  # Inspect the parent's range here, after any local splits. A lone site
  # still gets this callback, so "between" can appear without a pair.
  g$speciation$get_divergence_factor <- function(species, cluster_indices, ...) {
    record("between")
    if (is.null(first$vars)) {
      first$sites <- names(species$abundance)
      first$clusters <- cluster_indices
    }
    between
  }
  # Parapatric divergence acts between sites in the same metapopulation.
  # This callback sees their divergence after the between-cluster update.
  g$speciation$get_within_cluster_divergence_factor <- function(...) {
    record("within")
    within
  }
  g$dispersal$get_dispersal_values <- function(n, ...) rep(as.numeric(connected), n)
  g$trait_evolution$apply_trait_evolution <- function(species, ...) species$traits
  g$ecology$apply_ecology <- function(abundance, ...) abundance
  config$gen3sis <- g
  invisible(capture.output(
    run <- gen3sis2::run_simulation(config, path, file.path(path, "out"), verbose = 0)
  ))
  # Skip the initial census. The summary covers both time-steps, whereas
  # the saved species, phylogeny and callback order describe the first.
  first$summary <- run$summary$phylo_summary[-1, , drop = FALSE]
  first
}

test_that("local replacement leaves only the other parent site for clustering", {
  # Site 1 goes to the daughter. The parent is alive and well at site 2,
  # which should be the only site the clustering code sees for the parent.
  x <- run_speciation_case()
  expect_identical(x$events, c("site", "site", "split", "between"))
  expect_identical(x$sites, "2")
  expect_equal(x$clusters, 1)
  expect_length(x$species, 2L)
  expect_equal(x$vars$n_new_sp_ti, 1)
  expect_equal(x$vars$n_sp_added_ti, 1)
  expect_equal(sum(x$summary[, "speciations"]), 1)
  expect_equal(as.integer(x$phy$Ancestor[2]), 1L)
  expect_equal(x$phy$Descendent[2], 2)
  expect_equal(x$species[[1]]$abundance, c("2" = 10))
  expect_equal(x$species[[2]]$abundance, c("1" = 10))
  expect_equal(x$phy$Speciation.Type[2], "Sympatric")
  # A ghost population can linger in the traits or divergence data even
  # when the abundance vector looks right. Check every set of site IDs.
  for (i in 1:2) {
    sp <- x$species[[i]]
    site <- c("2", "1")[i]
    expect_identical(names(sp$abundance), site)
    expect_identical(rownames(sp$traits), site)
    expect_identical(names(sp$divergence$index), site)
    expect_identical(names(sp$divergence$within_site), site)
  }
})

test_that("overlap keeps both parent sites and a named ecological state", {
  # At site 1, ten individuals now belong to two species (6 + 4).
  # One ecological state is deliberate. R can drop its name on extraction.
  x <- run_speciation_case(parent_abundance = 6, with_state = TRUE)
  expect_identical(x$sites, c("1", "2"))
  expect_length(x$clusters, 2L)
  expect_equal(x$species[[1]]$abundance, c("1" = 6, "2" = 10))
  expect_equal(x$species[[2]]$abundance, c("1" = 4))
  expect_equal(x$species[[2]]$ecological_states["1", "food"], 1)
  expect_equal(x$species[[1]]$divergence$within_site[["1"]], 0)
  expect_equal(x$species[[2]]$divergence$within_site[["1"]], 0)
  expect_equal(sum(x$summary[, "speciations"]), 1)
})

test_that("replacement at the last site skips spatial clustering of the parent", {
  # A single increment puts the parent at just one site. This time,
  # local replacement really is the end of the line.
  x <- run_speciation_case(increment = 2)
  expect_identical(x$events, c("site", "split"))
  expect_length(x$species[[1]]$abundance, 0L)
  expect_equal(x$species[[2]]$abundance, c("1" = 10))
  expect_equal(sum(x$summary[, "speciations"]), 1)
  expect_equal(sum(x$summary[, "extinctions"]), 1)
})

test_that("omitting both within-site callbacks leaves the parent intact", {
  # Site 1 still has a trigger of 2. It should be harmless when the
  # config leaves sympatric speciation switched off.
  x <- run_speciation_case(parent_abundance = NULL)
  expect_identical(x$events, "between")
  expect_equal(x$species[[1]]$abundance, c("1" = 10, "2" = 10))
  expect_equal(sum(x$summary[, "speciations"]), 0)
})

test_that("allopatric divergence keeps self-distance zero in isolated sites", {
  # The 3s separate the two isolated metapopulations. The 2s on the
  # diagonal are bait. A population's distance to itself must stay zero.
  x <- run_speciation_case(parent_abundance = NULL, between = matrix(c(2, 3, 3, 2), 2))
  expect_identical(x$events, "between")
  expect_equal(x$vars$n_new_sp_ti, 1)
  expect_equal(x$phy$Speciation.Type[2], "Genetic")
  expect_equal(get_divergence_matrix(x$species[[1]])[1, 1], 0)
})

test_that("parapatric divergence acts within one connected metapopulation", {
  # With both sites in one metapopulation, between = 3 has no effect.
  # Only the within-cluster increment of 1 counts.
  x <- run_speciation_case(increment = c(0, 0), connected = TRUE, between = 3, within = 1)
  expect_identical(x$events, c("site", "site", "between", "within"))
  expect_equal(x$clusters, c(1, 1))
  # The pair stays together at the threshold (1) and splits above it (2).
  expect_equal(get_divergence_matrix(x$species[[1]])[1, 2], 1)
  expect_equal(unname(x$summary[, "speciations"]), c(0, 1))
})

test_that("local and spatial splits allocate distinct daughter IDs in one time-step", {
  # A busy day for the family tree. Daughter 2 arises within site 1.
  # The parent still occupies both sites, so a spatial split can give
  # site 2 to daughter 3 in the very same time-step.
  x <- run_speciation_case(parent_abundance = 6, between = 2)
  expect_equal(x$vars$n_new_sp_ti, 2)
  expect_equal(x$vars$n_sp_added_ti, 2)
  expect_equal(x$phy$Descendent, 1:3)
  # Both spatial modes share the historical "Genetic" label in the tree.
  expect_equal(x$phy$Speciation.Type[-1], c("Sympatric", "Genetic"))
  expect_equal(x$species[[3]]$abundance, c("2" = 10))
})

test_that("two simultaneous replacements produce one daughter per occupied site", {
  # Score both sites before splitting either one. Each site gets its own
  # daughter, and the parent has no sites left to cluster.
  x <- run_speciation_case(increment = c(2, 2))
  expect_identical(x$events, c("site", "site", "split", "split"))
  expect_length(x$species[[1]]$abundance, 0L)
  expect_equal(x$phy$Descendent, 1:3)
  expect_equal(x$species[[2]]$abundance, c("1" = 10))
  expect_equal(x$species[[3]]$abundance, c("2" = 10))
})

test_that("within-site divergence must exceed the threshold before a split", {
  # Here the score belongs to a single population. Reaching 1 on the
  # first time-step leaves it intact. The next increment takes it to 2.
  x <- run_speciation_case(increment = c(1, 0))
  expect_identical(x$events, c("site", "site", "between"))
  expect_equal(x$species[[1]]$divergence$within_site[["1"]], 1)
  expect_equal(unname(x$summary[, "speciations"]), c(0, 1))
})

test_that("the config skeleton uses the documented within-cluster arguments", {
  # The skeleton is the example users copy. A stale argument name here
  # would make its way into every new config built from it.
  path <- withr::local_tempfile(fileext = ".R")
  write_config_skeleton(path)
  config <- create_input_config(path)
  callback <- config$gen3sis$speciation$get_within_cluster_divergence_factor
  expect_identical(formals(callback), formals(get_within_cluster_divergence_factor))
  expect_false(config$flags$within_site_speciation_enabled)
})

test_that("a species can be created before optional config flags are set", {
  # A user building a config by hand can create an ancestor before
  # run_simulation() fills in the optional flags.
  config <- create_input_config(config_name = "scratch")
  config$gen3sis$initialization$initial_abundance <- 10
  expect_equal(create_species("1", config)$abundance, c("1" = 10))
})
