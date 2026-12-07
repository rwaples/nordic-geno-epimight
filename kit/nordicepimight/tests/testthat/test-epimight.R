test_that("the sandwich pairs probands through people outside the pool, who add nothing (#1)", {
  ped <- fixture_spec()$pedigree[, .(person_id = id, mother_id = mother, father_id = father)]
  probands <- paste0("c", 1:6)
  x <- c(1, 2, 3, 5, 7, 11)
  variance <- function(pedigree) {
    sandwich <- epimight:::SandwichAnalysis$new(pedigree = pedigree, probands = probands,
                                                max_degree = 3L)
    built <- sandwich$graph()
    # assemble_influence fills only pool rows, so everyone else has zero influence.
    psi <- matrix(0, built$graph$n, 1)
    psi[match(probands, built$person_id), 1] <- x
    list(ids = built$person_id, v = sandwich$calculate_pair_variances(built$graph, psi, 3L))
  }
  # c1-c3 and c4-c6 are two sibships; every pair across them is 1C through gp1 and gp2.
  a <- x[1:3]
  b <- x[4:6]
  fs <- sum(utils::combn(a, 2, prod)) + sum(utils::combn(b, 2, prod))
  full <- variance(ped)
  expect_setequal(full$ids, ped$person_id)
  expect_equal(full$v, sum(x^2) + 2 * (fs + sum(a) * sum(b)))
  # Without the parents' rows the probands' parents are external, and the cousins are lost.
  expect_equal(variance(ped[person_id %in% probands])$v, sum(x^2) + 2 * fs)
})

test_that("each EPIMIGHT call is planned once, with what rg needs", {
  analyses <- data.table(
    analysis_id = c("a", "b", "c"), analysis = c("h2", "rg", "rg"),
    trait = c("t1", "t1", "t2"), relatives_trait = c("t1", "t2", "t1"), relationship = "FS"
  )
  jobs <- plan_jobs(analyses, "birth_year")
  expect_setequal(jobs$job, c(
    "cif|t1", "cif|t2", "cif|t1|t1|FS", "cif|t2|t2|FS", "h2|t1|t1|FS", "h2|t2|t2|FS",
    "h2_pooled|t1|t1|FS", "h2_pooled|t2|t2|FS", "cif|t1|t2|FS", "cif|t2|t1|FS",
    "rg|t1|t2|FS", "rg|t2|t1|FS", "rg_pooled|t1|t2|FS", "rg_pooled|t2|t1|FS"
  ))
  rg <- jobs[job == "rg_pooled|t2|t1|FS", args][[1]]
  expect_equal(rg$meta_analyze, "fixed")
  expect_equal(rg$relatedness, 0.5)
  expect_equal(rg$cif_cross, list(index_trait = "t2", relatives_trait = "t1", relatives_kind = "FS",
                                  stratify_columns = list("birth_year")))
  expect_equal(jobs[job == "h2_pooled|t1|t1|FS", args][[1]]$method, "fixed")
})

test_that("epimight_runs splits the site's threads, never past them, and one run on Windows", {
  split <- function(threads, runs = NULL, windows = FALSE) {
    unlist(epimight_split(list(threads = threads, epimight_runs = runs), windows))
  }
  expect_equal(split(1L), c(runs = 1, threads = 1))
  expect_equal(split(8L), c(runs = 4, threads = 2))
  expect_equal(split(10L, 4L), c(runs = 4, threads = 2))
  expect_equal(split(2L, 4L), c(runs = 2, threads = 1))
  expect_equal(split(8L, 1L), c(runs = 1, threads = 8))
  expect_equal(split(8L, 4L, windows = TRUE), c(runs = 1, threads = 8))
})

# A pipeline whose calls read what earlier stages put in its cache, as EPIMIGHT's do: h2 reads
# a CIF entry, rg an h2 entry. Each result records the process that computed it.
fake_pipeline <- function() {
  e <- new.env()
  e$cache <- list()
  e$add_results <- function(type, results, args) e$cache[[paste(type, args$key)]] <- results
  e$get_results <- function(type, args) e$cache[[paste(type, args$key)]]
  call <- function(type, from_type) {
    function(key, from = NULL) {
      if (key == "die") tools::pskill(Sys.getpid(), tools::SIGKILL)
      base <- if (is.null(from)) nchar(key) else e$cache[[paste(from_type, from)]]$value
      if (is.null(base)) stop(sprintf("no %s entry for %s", from_type, from))
      r <- data.table(value = base * 2, pid = Sys.getpid())
      e$cache[[paste(type, key)]] <- r
      list(results = r)
    }
  }
  e$run_cif <- call("cif", NULL)
  e$run_h2 <- call("h2", "cif")
  e$run_rg <- call("rg", "h2")
  e
}

fake_jobs <- function(cif_keys = c("a", "bb", "ccc")) {
  job <- function(kind, method, key, from = NULL) {
    data.table(job = paste(kind, key), kind = kind, method = method,
               args = list(c(list(key = key), if (!is.null(from)) list(from = from))))
  }
  rbind(rbindlist(lapply(cif_keys, function(k) job("cif", "run_cif", k))),
        job("h2", "run_h2", "x", "bb"), job("h2", "run_h2", "y", "ccc"),
        job("rg", "run_rg", "z", "x"), job("rg_pooled", "run_rg", "w", "y"))
}

test_that("calls run at once read the stages before them and give the serial results", {
  skip_on_os("windows")
  jobs <- fake_jobs()
  quiet <- function(runs) {
    ran <- NULL
    utils::capture.output(ran <- run_jobs(fake_pipeline(), jobs, runs))
    ran
  }
  serial <- quiet(1L)
  forked <- quiet(2L)
  expect_equal(vapply(forked, `[[`, "", "status"), rep("ok", nrow(jobs)))
  value <- function(ran) vapply(ran, function(o) o$result$value, 0)
  expect_equal(value(forked), value(serial))
  expect_equal(value(forked), c(2, 4, 6, 8, 12, 16, 24))
  pids <- vapply(forked, function(o) o$result$pid, 0)
  # The first CIF runs in the parent, so EPIMIGHT's row index is built once; the rest fork.
  expect_equal(pids[1], Sys.getpid())
  expect_true(all(pids[-1] != Sys.getpid()))
})

test_that("a forked call whose process dies is an error, not a missing result", {
  skip_on_os("windows")
  ran <- NULL
  suppressWarnings(utils::capture.output(
    ran <- run_jobs(fake_pipeline(), fake_jobs(c("a", "die", "bb", "ccc")), 2L)
  ))
  expect_equal(ran[[2]]$status, "error")
  expect_match(ran[[2]]$error, "^the forked run of this call failed")
  expect_equal(ran[[3]]$status, "ok")
})
