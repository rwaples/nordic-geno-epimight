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

test_that("each trait gets a CIF with and without relatives per relationship", {
  analyses <- data.table(analysis_id = c("a", "b"), analysis = c("h2", "rg"), trait = "t2",
                         relatives_trait = c("t2", "t1"), relationship = "FS")
  jobs <- plan_relatives_jobs(analyses, "birth_year")
  expect_equal(jobs$job, c(paste0("cif_relatives|t1|", RELATIONSHIPS$relationship),
                           paste0("cif_relatives|t2|", RELATIONSHIPS$relationship)))
  expect_equal(jobs$args[[1]], list(index_trait = "t1",
                                    stratify_columns = list("birth_year", "cohort")))
})

test_that("a CIF with or without relatives is the population CIF of just those probands", {
  skip_on_os("windows")
  study <- repo_file("selftest", "toy", "site.yaml")
  skip_if_not(file.exists(study), "not run from the repository")
  inputs <- check_inputs(study, tempfile("check"), validate = skip_pedsum)$inputs
  stratify <- stratum_columns(inputs$study$stratify)
  built <- build_cohort(inputs)
  jobs <- plan_relatives_jobs(inputs$analyses, stratify)
  outcomes <- function(runs) {
    ran <- NULL
    utils::capture.output(ran <- run_relatives_jobs(
      built$relatives_n, jobs, list(runs = runs, threads = 1L, total = runs), stratify
    ))
    lapply(ran, function(o) o[c("status", "error", "result", "warnings")])
  }
  ran <- outcomes(1L)
  expect_equal(vapply(ran, `[[`, "", "status"), rep("ok", nrow(jobs)))
  expect_identical(outcomes(2L), ran)
  # The reference: EPIMIGHT's population CIF on a pipeline of its own over the cohort table's
  # rows of the trait and relationship, kept to the probands with relatives, or without.
  population_cif <- function(pool, trait) {
    as.data.table(epimight::Pipeline$new(pool = pool)$run_cif(
      index_trait = trait, stratify_columns = as.list(stratify)
    )$results)
  }
  compared <- 0L
  for (k in which(jobs$relationship %in% inputs$analyses$relationship)) {
    pool <- built$cohort[trait == jobs$index_trait[k] & relatives_kind == jobs$relationship[k]]
    for (with in c(TRUE, FALSE)) {
      curve <- RELATIVES_COHORTS[[if (with) "with" else "without"]]
      expected <- population_cif(pool[(relatives_n > 0L) == with], jobs$index_trait[k])
      expect_equal(ran[[k]]$result[cohort == curve, !"cohort"], expected)
      compared <- compared + 1L
    }
  }
  # Two traits, three relationships (PO, FS, HS), two curves each.
  expect_equal(compared, 12L)
})

test_that("epimight_runs splits the site's threads, never past them, and one run on Windows", {
  split <- function(threads, runs = NULL, windows = FALSE) {
    unlist(epimight_split(list(threads = threads, epimight_runs = runs), windows))
  }
  expect_equal(split(1L), c(runs = 1, threads = 1, total = 1))
  expect_equal(split(8L), c(runs = 4, threads = 2, total = 8))
  expect_equal(split(10L, 4L), c(runs = 4, threads = 2, total = 10))
  expect_equal(split(2L, 4L), c(runs = 2, threads = 1, total = 2))
  expect_equal(split(8L, 1L), c(runs = 1, threads = 8, total = 8))
  expect_equal(split(8L, 4L, windows = TRUE), c(runs = 1, threads = 8, total = 8))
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
    split <- list(runs = runs, threads = 1L, total = runs)
    utils::capture.output(ran <- run_jobs(fake_pipeline(), jobs, split))
    ran
  }
  serial <- quiet(1L)
  forked <- quiet(2L)
  expect_equal(vapply(forked, `[[`, "", "status"), rep("ok", nrow(jobs)))
  value <- function(ran) vapply(ran, function(o) o$result$value, 0)
  expect_equal(value(forked), value(serial))
  expect_equal(value(forked), c(2, 4, 6, 8, 12, 16, 24))
  pids <- vapply(forked, function(o) o$result$pid, 0)
  # Each stage's first call runs in the parent, so what EPIMIGHT builds lazily on first use
  # (the row index, the sandwich's graph) is built once; the rest of a stage forks.
  # A stage's one remaining call runs in the parent too, as mclapply would run it there.
  in_parent <- c(TRUE, FALSE, FALSE, TRUE, TRUE, TRUE, TRUE)
  expect_equal(pids == Sys.getpid(), in_parent)
})

test_that("a forked call whose process dies is an error, not a missing result", {
  skip_on_os("windows")
  ran <- NULL
  suppressWarnings(utils::capture.output(
    ran <- run_jobs(fake_pipeline(), fake_jobs(c("a", "die", "bb", "ccc")),
                    list(runs = 2L, threads = 1L, total = 2L))
  ))
  expect_equal(ran[[2]]$status, "error")
  expect_match(ran[[2]]$error, "^the forked run of this call failed")
  expect_equal(ran[[3]]$status, "ok")
})

test_that("a call whose parallel worker dies is an error, not a result short of its part", {
  skip_on_os("windows")
  # As EPIMIGHT's stratified CIF did up to f0d23aa (CumulativeIncidenceAnalysis-class.R:258-260
  # there): mclapply over the strata, then rbindlist, which drops the NULLs of a worker that died.
  mclapply <- parallel::mclapply
  strata <- function(key) {
    got <- mclapply(1:4, function(i) {
      if (i == 2) tools::pskill(Sys.getpid(), tools::SIGKILL)
      data.table(stratum = i)
    }, mc.cores = 2)
    list(results = rbindlist(got))
  }
  job <- data.table(job = "cif a", kind = "cif", method = "run_cif", args = list(list(key = "a")))
  o <- run_job(list(run_cif = strata), job)
  expect_equal(o$status, "error")
  expect_match(o$error, WORKER_FAILED, fixed = TRUE)
  expect_null(o$result)
})

test_that("a call whose parallel worker stops with an error gives that error", {
  skip_on_os("windows")
  # As EPIMIGHT's stratified CIF does since ccd50bf: a worker's error comes back as a
  # try-error, and the CIF stops naming it.
  mclapply <- parallel::mclapply
  strata <- function(key) {
    got <- mclapply(1:4, function(i) if (i == 2) stop("no time left in stratum 2") else i,
                    mc.cores = 2)
    failed <- Filter(function(r) inherits(r, "try-error"), got)
    if (length(failed) > 0) stop("a stratum failed: ", trimws(failed[[1]]))
    list(results = data.table(stratum = unlist(got)))
  }
  job <- data.table(job = "cif a", kind = "cif", method = "run_cif", args = list(list(key = "a")))
  o <- run_job(list(run_cif = strata), job)
  expect_equal(o$status, "error")
  expect_match(o$error,
               paste0("^", WORKER_FAILED, ": a stratum failed: .*no time left in stratum 2"))
  expect_null(o$result)
})

test_that("the real pipeline gives the same outcomes with 2 runs as with 1", {
  skip_on_os("windows")
  inputs <- check_fixture()$inputs
  cohort <- build_cohort(inputs)$cohort
  pedigree <- inputs$pedigree[, .(person_id = id, mother_id = mother, father_id = father)]
  jobs <- plan_jobs(inputs$analyses, stratum_columns(inputs$study$stratify))
  outcomes <- function(runs) {
    pipeline <- suppressWarnings(epimight::Pipeline$new(pool = cohort, pedigree = pedigree,
                                                        max_degree = 3L))
    ran <- NULL
    utils::capture.output(ran <- run_jobs(pipeline, jobs,
                                          list(runs = runs, threads = 1L, total = runs)))
    lapply(ran, function(o) o[c("status", "error", "result", "warnings")])
  }
  serial <- outcomes(1L)
  expect_true(any(vapply(serial, `[[`, "", "status") == "ok"))
  expect_true(all(c("h2", "h2_pooled", "rg", "rg_pooled") %in% jobs$kind))
  expect_identical(outcomes(2L), serial)
})
