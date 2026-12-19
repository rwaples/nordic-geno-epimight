# Step 3, epimight: one EPIMIGHT Pipeline over the cohort table and the pedigree,
# and one call per distinct estimate the analyses need. Then, per trait and relationship,
# the trait's population CIF over a pool of its own that splits the probands into those
# with and without a relative of the relationship (relatives_n.tsv). Every call runs inside
# tryCatch; the tables step decides which errors EPIMIGHT was bound to raise. Writes
# 3_epimight/results.rds (each call's arguments, outcome and unrounded result) and
# jobs.tsv (each call's outcome and time).

POOLED_METHOD <- "fixed"

cif_args <- function(stratify, index, relatives = NULL, relationship = NULL) {
  args <- list(index_trait = index)
  if (!is.null(relatives)) {
    args <- c(args, list(relatives_trait = relatives, relatives_kind = relationship))
  }
  c(args, list(stratify_columns = as.list(stratify)))
}

h2_args <- function(stratify, trait, relationship, relatedness) {
  list(cif_pop = cif_args(stratify, trait),
       cif_fh = cif_args(stratify, trait, trait, relationship),
       relatedness = relatedness)
}

job_id <- function(kind, index, relatives = NA, relationship = NA) {
  paste(c(kind, index, stats::na.omit(c(relatives, relationship))), collapse = "|")
}

# Every call the analyses need, each once: the population CIF of each trait, then per
# trait and relationship its family-history CIF, h2 and pooled h2, then per rg analysis its
# cross CIF, rg and pooled rg. An rg also needs both traits' h2 tables (for its ages).
plan_jobs <- function(analyses, stratify) {
  relatedness <- function(rel) RELATIONSHIPS$relatedness[match(rel, RELATIONSHIPS$relationship)]
  h2_of <- unique(rbind(analyses[, .(trait, relationship)],
                        analyses[analysis == "rg", .(trait = relatives_trait, relationship)]))
  job <- function(kind, method, index, relatives, rel, args) {
    data.table(job = job_id(kind, index, relatives, rel), kind = kind, method = method,
               index_trait = index, relatives_trait = relatives, relationship = rel,
               args = list(args))
  }
  population <- lapply(unique(h2_of$trait), function(t) {
    job("cif", "run_cif", t, NA, NA, cif_args(stratify, t))
  })
  same_trait <- lapply(seq_len(nrow(h2_of)), function(k) {
    t <- h2_of$trait[k]
    rel <- h2_of$relationship[k]
    h2 <- h2_args(stratify, t, rel, relatedness(rel))
    rbind(job("cif", "run_cif", t, t, rel, cif_args(stratify, t, t, rel)),
          job("h2", "run_h2", t, t, rel, h2),
          job("h2_pooled", "run_h2_pooled", t, t, rel, c(h2, list(method = POOLED_METHOD))))
  })
  rg <- unique(analyses[analysis == "rg", .(trait, relatives_trait, relationship)])
  cross <- lapply(seq_len(nrow(rg)), function(k) {
    i <- rg$trait[k]
    j <- rg$relatives_trait[k]
    rel <- rg$relationship[k]
    args <- list(h2_t1 = h2_args(stratify, i, rel, relatedness(rel)),
                 h2_t2 = h2_args(stratify, j, rel, relatedness(rel)),
                 relatedness = relatedness(rel),
                 cif_cross = cif_args(stratify, i, j, rel))
    rbind(job("cif", "run_cif", i, j, rel, cif_args(stratify, i, j, rel)),
          job("rg", "run_rg", i, j, rel, args),
          job("rg_pooled", "run_rg", i, j, rel, c(args, list(meta_analyze = POOLED_METHOD))))
  })
  unique(rbindlist(c(population, same_trait, cross)), by = "job")
}

# The `cohort` stratum of a cif_relatives pool, which names the curve in cif.tsv.
RELATIVES_COHORTS <- c(with = "with_relatives", without = "without_relatives")

# One cif_relatives call per trait the analyses use and per relationship, in RELATIONSHIPS
# order: the trait's population CIF over relatives_pool, stratified also by `cohort`.
plan_relatives_jobs <- function(analyses, stratify) {
  traits <- sort(unique(c(analyses$trait, analyses$relatives_trait)), method = "radix")
  jobs <- CJ(index_trait = traits, relationship = RELATIONSHIPS$relationship, sorted = FALSE)
  jobs[, `:=`(job = mapply(job_id, "cif_relatives", index_trait, NA, relationship,
                           USE.NAMES = FALSE),
              kind = "cif_relatives", method = "run_cif", relatives_trait = NA_character_,
              args = lapply(index_trait, function(t) cif_args(c(stratify, "cohort"), t)))]
  setcolorder(jobs, c("job", "kind", "method", "index_trait", "relatives_trait",
                      "relationship", "args"))[]
}

# One cif_relatives call's pool: the trait's rows of relatives_n.tsv with the columns
# EPIMIGHT's pool requires, relatives_kind the relationship and relatives_n its count, and
# `cohort` with_relatives where that count is above 0 (a relative with a row in the trait's
# file, inside the relatives' window), else without_relatives.
relatives_pool <- function(counts, trait, relationship, stratify) {
  rows <- which(counts$trait == trait)
  n <- counts[[paste0("relatives_n_", relationship)]][rows]
  cbind(counts[rows, c("person_id", "trait", "trait_status", "trait_age", stratify), with = FALSE],
        relatives_kind = relationship, relatives_n = n, relatives_n_trait = 0L,
        cohort = ifelse(n > 0L, RELATIVES_COHORTS[["with"]], RELATIVES_COHORTS[["without"]]))
}

# A cif_relatives call's pipeline, built from its pool when the call runs, inside run_job, so
# its time and any error are the call's. No pedigree: a CIF has no sandwich.
relatives_pipeline <- function(counts, job, stratify) {
  list(run_cif = function(...) {
    pool <- relatives_pool(counts, job$index_trait, job$relationship, stratify)
    epimight::Pipeline$new(pool = pool)$run_cif(...)
  })
}

# The stages of the step's calls: each reads the cache the stages before it filled (the CIF
# curves; the h2s, which h2_pooled and rg read; the rgs, which rg_pooled reads), so the calls
# of one stage can run at once. CACHE_TYPES is the cache each call fills, under its own
# arguments.
STAGES <- c(cif = 1L, h2 = 2L, h2_pooled = 3L, rg = 3L, rg_pooled = 4L)
CACHE_TYPES <- c(cif = "cif", h2 = "h2", h2_pooled = "h2_pooled", rg = "rg", rg_pooled = "rg")
FORK_FAILED <- "the forked run of this call failed"
WORKER_FAILED <- "a parallel worker of this call failed or was killed, and part of its result lost"

# How the epimight step splits the site's threads: `epimight_runs` calls at once, at most
# `threads`, each a fork with `threads %/% runs` threads for pedigreegraph's pool and
# EPIMIGHT's CIF mclapply; data.table runs on one thread in a fork. A call run in the parent
# uses all `threads` for data.table and mclapply; pedigreegraph's pool keeps the per-run
# count, which a process can't change. Each fork holds its own working copy of a call's
# data, so memory grows with runs. Windows can't fork, so it runs one call at a time.
epimight_split <- function(study, windows = .Platform$OS.type == "windows") {
  threads <- study$threads %||% 1L
  runs <- if (windows) 1L else min(study$epimight_runs %||% 4L, threads)
  list(runs = runs, threads = max(1L, threads %/% runs), total = threads)
}

report_job <- function(job, o) {
  cat(sprintf("  %-50s %-5s %6.1fs%s\n", job$job, o$status, o$seconds,
              if (is.na(o$error)) "" else paste0("  ", o$error)))
  flush(stdout())
}

# A call run in the parent, with data.table and mclapply on `n` threads.
parent_job <- function(pipeline, job, n) {
  old <- data.table::setDTthreads(n)
  old_cores <- options(mc.cores = n)
  on.exit({
    data.table::setDTthreads(old)
    options(old_cores)
  })
  o <- run_job(pipeline, job)
  report_job(job, o)
  o
}

# Every call's outcome, in `jobs` order: one stage at a time, its calls `split$runs` at once.
# The first call of each stage runs in the parent, so what EPIMIGHT builds lazily on first
# use is built once and every fork shares it: the pool's row index in get_tte
# (rwaples/epimight#14) on the first CIF, the sandwich's pedigree graph on the first h2. A
# forked call's cache entry is added to the parent's pipeline, so the next stage's forks read
# it as a serial run would; the results are the same as a serial run's.
run_jobs <- function(pipeline, jobs, split) {
  ran <- vector("list", nrow(jobs))
  stage <- STAGES[jobs$kind]
  for (s in sort(unique(stage))) {
    idx <- which(stage == s)
    if (split$runs == 1) {
      for (i in idx) ran[[i]] <- parent_job(pipeline, jobs[i], split$total)
      next
    }
    ran[[idx[1]]] <- parent_job(pipeline, jobs[idx[1]], split$total)
    rest <- idx[-1]
    # mclapply runs a single call in the parent, so one left runs as a parent call.
    if (length(rest) == 1) ran[[rest]] <- parent_job(pipeline, jobs[rest], split$total)
    if (length(rest) > 1) ran[rest] <- forked_jobs(pipeline, jobs, rest, split)
  }
  ran
}

# The calls `idx` forked `split$runs` at a time, each fork's outcome `run(i)`. Each fork
# prints its line when it ends. A fork that died (killed for memory, say) is an error the
# tables step stops on.
in_forks <- function(jobs, idx, split, run) {
  got <- parallel::mclapply(idx, function(i) {
    # data.table drops to one thread in a fork, and must stay there: OpenMP can hang in a
    # child after the parent used it. EPIMIGHT's CIF mclapply takes the run's share.
    options(mc.cores = split$threads)
    o <- run(i)
    report_job(jobs[i], o)
    o
  }, mc.cores = split$runs, mc.preschedule = FALSE)
  lapply(seq_along(idx), function(k) {
    o <- got[[k]]
    if (!is.list(o) || is.null(o$status)) {
      why <- if (inherits(o, "try-error")) trimws(as.character(o)) else
        "no result returned (most likely killed for lack of memory)"
      o <- list(status = "error", error = paste0(FORK_FAILED, ": ", why), result = NULL,
                sandwich = NULL, seconds = NA_real_, warnings = "")
      report_job(jobs[idx[k]], o)
    }
    o
  })
}

# The calls `idx` on `pipeline`, forked. Each fork returns, with its outcome, its cache entry
# when that differs from the result, and the entry is added here.
forked_jobs <- function(pipeline, jobs, idx, split) {
  got <- in_forks(jobs, idx, split, function(i) {
    o <- run_job(pipeline, jobs[i])
    entry <- if (o$status == "ok") pipeline$get_results(CACHE_TYPES[[jobs$kind[i]]], jobs$args[[i]])
    o$cache <- if (!is.null(entry) && identical(entry, o$result)) "result" else entry
    o
  })
  lapply(seq_along(idx), function(k) {
    o <- got[[k]]
    job <- jobs[idx[k]]
    entry <- if (identical(o$cache, "result")) o$result else o$cache
    if (!is.null(entry)) pipeline$add_results(CACHE_TYPES[[job$kind]], entry, job$args[[1]])
    o$cache <- NULL
    o
  })
}

# The cif_relatives calls, each on its own pipeline over `counts` (relatives_n.tsv), so none
# reads another's cache: `split$runs` at a time in forks, or one at a time in the parent when
# there is one run (Windows) or one call.
run_relatives_jobs <- function(counts, jobs, split, stratify) {
  pipeline_of <- function(i) relatives_pipeline(counts, jobs[i], stratify)
  idx <- seq_len(nrow(jobs))
  if (split$runs == 1 || length(idx) == 1) {
    return(lapply(idx, function(i) parent_job(pipeline_of(i), jobs[i], split$total)))
  }
  in_forks(jobs, idx, split, function(i) run_job(pipeline_of(i), jobs[i]))
}

# Whether warning `w` came from mclapply, which warns, and goes on, when a worker returned no
# result (killed, most often for lack of memory) or an error. Read from the call, as the
# message is translated.
from_mclapply <- function(w) {
  call <- conditionCall(w)
  is.call(call) && sub("^parallel:::?", "", deparse(call[[1]])[1]) == "mclapply"
}

# A call's outcome. A warning from mclapply fails it, with WORKER_FAILED, which the tables step
# reads, in front of its error: up to f0d23aa, EPIMIGHT's stratified CIF bound what its workers
# returned (CumulativeIncidenceAnalysis-class.R:258-260 there), so a lost worker's strata were
# missing from an "ok" result. Since ccd50bf EPIMIGHT stops on that, naming a failed worker's
# error, so the call goes on to that stop, and is failed only if it does not come.
run_job <- function(pipeline, job) {
  started <- proc.time()[["elapsed"]]
  warnings <- character()
  lost <- NULL
  outcome <- tryCatch(
    withCallingHandlers(
      {
        res <- do.call(pipeline[[job$method]], job$args[[1]])
        if (!is.null(lost)) stop(lost, call. = FALSE)
        list(status = "ok", error = NA_character_, result = as.data.table(res$results),
             sandwich = res$metadata$sandwich)
      },
      warning = function(w) {
        if (from_mclapply(w)) {
          lost <<- conditionMessage(w)
        } else {
          warnings <<- c(warnings, conditionMessage(w))
        }
        invokeRestart("muffleWarning")
      }
    ),
    error = function(e) {
      error <- conditionMessage(e)
      if (!is.null(lost)) error <- paste0(WORKER_FAILED, ": ", error)
      list(status = "error", error = error, result = NULL, sandwich = NULL)
    }
  )
  c(outcome, list(seconds = proc.time()[["elapsed"]] - started,
                  warnings = paste(unique(warnings), collapse = " | ")))
}

# cohort.tsv and relatives_n.tsv, with the stratify columns as stratum_columns(stratify).
read_cohort <- function(path, stratify) {
  classes <- list(character = c("person_id", "trait", "relatives_kind", stratify),
                  integer = c("trait_status", "relatives_n", "relatives_n_trait"),
                  numeric = "trait_age")
  strata_in(fread(path, sep = "\t", colClasses = classes, na.strings = "NA"), stratify)
}

read_relatives_n <- function(path, stratify) {
  classes <- list(character = c("person_id", "trait", stratify),
                  integer = c("trait_status", RELATIVES_N_COLUMNS), numeric = "trait_age")
  strata_in(fread(path, sep = "\t", colClasses = classes, na.strings = "NA"), stratify)
}

# The analyses' calls on one pipeline over the cohort table and the pedigree, which live only
# in this function, so they are freed before the cif_relatives calls.
run_analysis_jobs <- function(out, inputs, jobs, split) {
  study <- inputs$study
  cohort <- read_cohort(file.path(step_dir(out, "cohort"), "cohort.tsv"), study$stratify)
  pedigree <- inputs$pedigree[, .(person_id = id, mother_id = mother, father_id = father)]
  # rhh_sandwich: rg results also get rhh's pedigree-pair sandwich SE (rwaples/epimight#12).
  pipeline <- suppressWarnings(epimight::Pipeline$new(pool = cohort, pedigree = pedigree,
                                                      max_degree = study$max_degree,
                                                      rhh_sandwich = TRUE))
  run_jobs(pipeline, jobs, split)
}

run_epimight <- function(study_path, out, dir) {
  inputs <- readRDS(file.path(step_dir(out, "check"), "inputs.rds"))
  study <- inputs$study
  options(pedigreegraph.progress = FALSE)
  started <- proc.time()[["elapsed"]]
  strata <- stratum_columns(study$stratify)
  analysis_jobs <- plan_jobs(inputs$analyses, strata)
  relatives_jobs <- plan_relatives_jobs(inputs$analyses, strata)
  split <- epimight_split(study)
  cat(sprintf(paste("epimight: %d calls (%d of them CIFs with and without relatives), %d at a",
                    "time, %d thread(s) each\n"),
              nrow(analysis_jobs) + nrow(relatives_jobs), nrow(relatives_jobs), split$runs,
              split$threads))
  ran <- run_analysis_jobs(out, inputs, analysis_jobs, split)
  # The cif_relatives calls need none of the check's inputs; their forks start from a parent
  # that holds only relatives_n.tsv and the results.
  rm(inputs)
  invisible(gc())
  counts <- read_relatives_n(file.path(step_dir(out, "cohort"), "relatives_n.tsv"),
                             study$stratify)
  ran <- c(ran, run_relatives_jobs(counts, relatives_jobs, split, strata))
  jobs <- rbind(analysis_jobs, relatives_jobs)
  results <- stats::setNames(lapply(ran, `[[`, "result"), jobs$job)
  jobs[, `:=`(status = vapply(ran, `[[`, "", "status"),
              error = vapply(ran, `[[`, "", "error"),
              warnings = vapply(ran, `[[`, "", "warnings"),
              seconds = vapply(ran, `[[`, 0, "seconds"),
              sandwich_batch_size = vapply(ran, function(o) o$sandwich$batch_size %||% NA_real_, 0),
              sandwich_passes = vapply(ran, function(o) o$sandwich$passes %||% NA_real_, 0))]
  saveRDS(list(jobs = jobs, results = results,
               wall_seconds = proc.time()[["elapsed"]] - started, split = split,
               installed = installed_sources(), r_version = R.version.string),
          file.path(dir, "results.rds"))
  fwrite(jobs[, !"args"], file.path(dir, "jobs.tsv"), sep = "\t", na = "NA")
  cat(sprintf("epimight: %d calls, %d ok, %d errors (the tables step checks them)\n", nrow(jobs),
              sum(jobs$status == "ok"), sum(jobs$status == "error")))
  TRUE
}
