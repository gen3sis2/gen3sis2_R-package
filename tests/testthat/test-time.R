# Time moves forward, but the engine counts down to the last available date.
# Read down any column to see how one date appears in the default spaces.
#
#   Time (Myr)          -6  -5  -4  -3  -2  -1   0
#   Time column          1   2   3   4   5   6   7
#   Engine index (ti)    6   5   4   3   2   1   0
#
# Starting at -6 Myr with a 2 Myr step gives four rounds of evolution.
# The observer may see fewer, but all four still have to happen.

# Leave from, to or by as NA to inherit that value from the spaces.
time_duration <- function(from = NA, to = NA, by = NA, unit = "Myr") {
  list(from = from, to = to, by = by, unit = unit)
}

# One lineage lives at two sites. A restart reuses the same directory so
# we can check which steps the observer appends to the original log.
run_time_case <- function(duration, spaces = time_duration(-6, 0, 1),
                          observer = "all", verbose = 1, die_at = Inf,
                          path = withr::local_tempdir(), restart = NA) {
  if (is.na(restart)) {
    times <- seq(spaces$from, spaces$to, by = spaces$by)
    # Both sites get the time column number as their environmental value.
    # Ecology removes both populations on the first visit to column die_at
    # or later. With die_at = Inf, the lineage survives.
    env <- cbind(x = 1:2, y = 1:2, rbind(seq_along(times), seq_along(times)))
    rownames(env) <- c("1", "2")
    colnames(env)[-(1:2)] <- paste0(times, spaces$unit)
    input <- create_spaces(
      env = list(temp = env), type = "points", geodynamic = FALSE,
      duration = spaces, type_spec = list(res = 1),
      area = list(extent = c(0, 3, 0, 3), total_area = 2, n_sites = 2, unit = "km2"),
      cost_function = list(function(source, dest) 1)
    )
    saveRDS(input, file.path(path, "spaces.rds"))
    dir.create(file.path(path, "distances_full"))
    distances <- matrix(c(0, 1, 1, 0), 2, dimnames = list(rownames(env), rownames(env)))
    saveRDS(distances, file.path(path, "distances_full", "distances_full_0.rds"))
  }

  config <- create_input_config(system.file(
    "extdata", "TestConfigs", "TestConfig.R", package = "gen3sis2"
  ), config_name = "clock")
  g <- config$gen3sis
  g$general$duration <- duration
  g$general$environmental_ranges <- list()
  g$general$trait_names <- c("temp", "dispersal")
  g$general$end_of_timestep_observer <- function(data, vars, config) {
    cat(vars$ti, "\n", file = file.path(config$directories$output, "observed"), append = TRUE)
    runif(1) # The observer gets a random draw. The species should never notice.
  }
  g$initialization$create_ancestor_species <- function(space, config) {
    parent <- create_species(c("1", "2"), config)
    parent$traits[,] <- 0
    list(parent)
  }
  g$dispersal$get_dispersal_values <- function(n, ...) rep(0, n)
  g$speciation$get_divergence_factor <- function(...) 0
  # The test config fixes the seed. An extra step or a stray random draw
  # will show up in the traits, even if the species count stays the same.
  g$trait_evolution$apply_trait_evolution <- function(species, ...) {
    traits <- species$traits
    traits[, "temp"] <- traits[, "temp"] + runif(nrow(traits))
    traits
  }
  g$ecology$apply_ecology <- function(abundance, traits, local_environment, config) {
    if (local_environment[1, 1] >= die_at) abundance * 0 else abundance
  }
  config$gen3sis <- g

  # Keep startup messages separate from the progress log. Only silence
  # the two warnings we deliberately trigger by changing units or step size.
  messages <- capture.output(invisible(capture.output(
    run <- withCallingHandlers(
      gen3sis2::run_simulation(
        config, path, file.path(path, "out"), save_state = "all",
        timestep_restart = restart, call_observer = observer, verbose = verbose
      ),
      warning = function(w) {
        if (grepl("^(Config times are converted|Each simulation step spans)", conditionMessage(w))) {
          invokeRestart("muffleWarning")
        }
      }
    )
  )), type = "message")

  output <- run$parameters$directories$output
  # The "initial" row describes the ancestor before the first step.
  # The remaining rows tell us when the engine ran. The observer's own
  # log tells us which of those steps it actually saw.
  steps <- as.integer(rownames(run$summary$phylo_summary)[-1])
  history <- lapply(steps, function(i) {
    state <- readRDS(file.path(output, "val", paste0("val_t_", i, ".rds")))
    list(species = state$data$all_species, seed = state$config$seed, phy = state$data$phy)
  })
  list(steps = steps, observed = scan(file.path(output, "observed"), quiet = TRUE),
       duration = run$parameters$gen3sis$general$duration, messages = messages,
       summary = run$summary, history = history,
       phy = read.table(file.path(output, "phy.txt"), header = TRUE))
}

test_that("missing bounds and increments inherit the physical times of the spaces", {
  # These are the same seven dates in Myr and kyr. Leave out one value
  # at a time and check that the lineage follows exactly the same history.
  spaces <- time_duration(-5, 1, 1)
  explicit <- time_duration(-5000, 1000, 1000, "kyr")
  reference <- run_time_case(explicit, spaces)
  for (field in c("from", "to", "by")) {
    d <- explicit
    d[[field]] <- NA
    inherited <- run_time_case(d, spaces)
    expect_equal(inherited$duration, explicit)
    expect_identical(inherited$steps, 6:0)
    expect_identical(inherited$history, reference$history)
  }

  # In the other direction, 1 kyr is 0.001 Myr. Copying just the 1 would
  # leave only three visits (-2, -1 and 0 Myr), skipping 1,998 steps.
  # Check the schedule directly to avoid writing 2,001 checkpoints.
  config <- create_empty_config()
  config$gen3sis$general$duration <- time_duration(-2, 0, NA, "Myr")
  inputs <- list(duration = time_duration(-2000, 0, 1, "kyr"),
                 timesteps = paste0(-2000:0, "kyr"))
  expect_warning(val <- setup_variables(config, list(inputs = inputs), list()), "converted")
  expect_identical(val$vars$steps, 2000:0)
  expect_equal(val$config$gen3sis$general$duration$by, 0.001)
})

test_that("an unaligned end is a bound and reporting leaves the trajectory intact", {
  # From -5 we land on -3 and -1 Myr. The next step would take us to +1.
  # Squeezing in 0 would give evolution an extra turn just to hit the bound.
  d <- time_duration(-5, 0, 2)
  reported <- run_time_case(d)
  quiet <- run_time_case(d, verbose = 0)
  expect_identical(reported$steps, c(5L, 3L, 1L))
  expect_equal(reported$duration$to, 0)
  note <- grep("requested end time", reported$messages, value = TRUE)
  expect_length(note, 1L)
  expect_match(note, "to = 0 Myr.*-5 Myr.*2 Myr.*-1 Myr")
  expect_false(any(grepl("requested end time", quiet$messages)))
  expect_identical(reported$history, quiet$history)
  expect_identical(reported$summary, quiet$summary)

  aligned <- run_time_case(time_duration(-4, 0, 2))
  expect_identical(aligned$steps, c(4L, 2L, 0L))
  expect_false(any(grepl("requested end time", aligned$messages)))

  # A short window can have the same first and last census. Observe it once.
  single <- run_time_case(time_duration(-4, -3, 2), observer = NA)
  expect_identical(single$steps, 4L)
  expect_equal(single$observed, 4)

  # Here the spaces have no column for -0.5 Myr. Changing the step size
  # alone could never get us there, so the message should say why.
  unavailable <- run_time_case(time_duration(-5, -0.5, 1))
  expect_true(any(grepl("unavailable in the spaces", unavailable$messages)))
})

test_that("decimal labels tolerate round-off while missing times still fail", {
  # At the same date, -0.3 + 3 * 0.1 can give 5.55e-17 while
  # -0.2 + 2 * 0.1 gives 0. Both must select the same environment.
  spaces <- time_duration(-0.3, 0.3, 0.1)
  subset <- run_time_case(time_duration(-0.2, 0.2, 0.1), spaces)
  expect_identical(subset$steps, 5:1)
  expect_false(any(grepl("requested end time", subset$messages)))
  expect_identical(run_time_case(time_duration(-200, 200, 100, "kyr"), spaces)$steps, 5:1)
  expect_identical(run_time_case(time_duration(), time_duration(-0.3, -0.2, 0.1))$steps, 1:0)

  # These dates really are missing. The first run starts just off the grid.
  # The second starts on it but asks for -0.15 Myr on the very next step.
  expect_error(run_time_case(time_duration(-0.200000001, 0.2, 0.1), spaces), "No space")
  expect_error(run_time_case(time_duration(-0.3, 0.3, 0.15), spaces), "No space")

  zero <- run_time_case(time_duration(-0.3, 0.1, 0.3), spaces)
  expect_true(any(grepl("end at time-step 3 (0Myr)", zero$messages, fixed = TRUE)))
  expect_true(any(grepl("last scheduled time is 0 Myr", zero$messages, fixed = TRUE)))

  # The same instant can be written as 700 kyr or 0.7 Myr. Inheriting
  # either end of a one-census window must still select that instant.
  upper <- run_time_case(time_duration(700, NA, 100, "kyr"), time_duration(-0.3, 0.7, 0.1))
  lower <- run_time_case(time_duration(NA, -700, 100, "kyr"), time_duration(-0.7, 0.3, 0.1))
  expect_identical(upper$steps, 0L)
  expect_identical(lower$steps, 10L)
  expect_error(run_time_case(time_duration(0.2, 0.199999999, 0.1), spaces), "out of bounds")

  # Subtracting two dates near -1,000,000 yr can lose precision.
  # Deliberately shifting the start by 1e-7 yr should still fail.
  old <- time_duration(-1e6, -999999.99, 0.001, "yr")
  window <- time_duration(-999999.999, -999999.99, 0.001, "yr")
  expect_identical(run_time_case(window, old)$steps, 9:0)
  window$from <- window$from + 1e-7
  expect_error(run_time_case(window, old), "No space")
})

test_that("observer counts sample the simulated steps and preserve dense rounding", {
  # One extra observation goes between the endpoints. Index 3 looks
  # tempting, but the simulation never visits it. Of the two equally
  # close steps (4 and 2), the earlier one is 4.
  d <- time_duration(-6, 0, 2)
  all_steps <- run_time_case(d)
  sampled <- run_time_case(d, observer = 1)
  expect_equal(all_steps$observed, c(6, 4, 2, 0))
  expect_equal(sampled$observed, c(6, 4, 0))
  expect_identical(sampled$history, all_steps$history)
  expect_equal(run_time_case(d, observer = NA)$observed, c(6, 0))
  expect_equal(run_time_case(d, observer = 10)$observed, all_steps$observed)

  # Two extra observations divide the run from 5 to 0 into thirds.
  # Keep the original rounding for consecutive indices, so 10/3 and 5/3
  # round up to 4 and 2.
  expect_equal(run_time_case(time_duration(-5, 0, 1), observer = 2)$observed, c(5, 4, 2, 0))
})

test_that("the first absence is dated at a simulated step, including on restart", {
  path <- withr::local_tempdir()
  d <- time_duration(-6, -1, 2)

  # We visit 6, 4 and 2. The third time column (die_at = 3) is index 4,
  # our second census. We skipped index 5, so 4 is the first recorded absence.
  # The lineage is still gone at 2. It only gets to go extinct once.
  full <- run_time_case(d, observer = 1, die_at = 3, path = path)
  expect_identical(full$steps, c(6L, 4L, 2L))
  expect_equal(full$summary$phylo_summary["4", "extinctions"], 1)
  expect_equal(full$phy$Extinction.Time, 4)
  expect_equal(full$history[[2]]$phy$Extinction.Time, 4)

  # Restart just before the extinction. The checkpoint already includes
  # index 6, so only 4 and 2 should be added to the observer's log.
  resumed <- run_time_case(d, observer = 1, die_at = 3, path = path, restart = 6)
  expect_identical(resumed$history, full$history)
  expect_identical(resumed$summary, full$summary)
  expect_identical(resumed$phy, full$phy)
  expect_equal(resumed$observed, c(full$observed, 4, 2))

  # At the last census (2), a survivor carries 2 - 1 in phy.txt by convention.
  # A lineage that disappears at this census gets the actual index, 2.
  expect_equal(run_time_case(d)$phy$Extinction.Time, 1)
  expect_equal(run_time_case(d, die_at = 5)$phy$Extinction.Time, 2)
  expect_equal(run_time_case(time_duration(-6, -2, 1), die_at = 3)$phy$Extinction.Time, 4)
})
