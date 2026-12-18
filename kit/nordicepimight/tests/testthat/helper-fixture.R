# A small valid study: three generations, six probands (c1-c6) in two trait files.
# `edit` receives the spec and returns it changed; write_fixture writes it to a new folder
# as a site file (site.yaml), a plan folder and a data folder, and returns the site file.

fixture_spec <- function() {
  pedigree <- data.table(
    id = c("gp1", "gp2", "p1", "p2", "p3", "p4", "c1", "c2", "c3", "c4", "c5", "c6"),
    mother = c(NA, NA, "gp2", NA, "gp2", NA, "p2", "p2", "p2", "p3", "p3", "p3"),
    father = c(NA, NA, "gp1", NA, "gp1", NA, "p1", "p1", "p1", "p4", "p4", "p4"),
    sex = c(1, 2, 1, 2, 2, 1, 1, 2, 1, 2, 1, 2),
    birth_date = c("1900-03-01", "1902-05-01", "1925-01-01", "1926-01-01", "1928-01-01",
                   "1927-01-01", "1950-02-01", "1952-03-01", "1955-04-01", "1951-05-01",
                   "1953-06-01", "1957-07-01")
  )
  outcome <- function(status, age) data.table(id = paste0("c", 1:6), status = status, age = age)
  list(
    site = list(site = "fixture", plan = "plan/plan.yaml", data_folder = "data",
                pedigree_path = "data/pedigree.tsv", study_end = "2023-12-31"),
    plan = list(traits = "traits.tsv", analyses = "analyses.tsv", stratify = "birth_year",
                birth_year_bin = 25L),
    pedigree = pedigree,
    traits = data.table(trait = c("t1", "t2"), type = "tte", file = c("t1.tsv", "t2.tsv")),
    analyses = data.table(analysis_id = c("h2_t1_FS", "rg_t1_t2_FS"), analysis = c("h2", "rg"),
                          trait = "t1", relatives_trait = c("t1", "t2"), relationship = "FS"),
    relative_windows = NULL,
    trait_files = list(
      t1.tsv = outcome(c(1, 0, 2, 1, 0, 0), c(30.5, 68.25, 40, 45.75, 70.1, 66)),
      t2.tsv = outcome(c(0, 1, 0, 0, 1, 0), c(73.5, 50, 68.5, 72.5, 20.2, 66.3))
    )
  )
}

# Trait file rows with `trait`, and a status_date `age` years after birth and a code for
# each case, unless they already have a status_date. Drops `age`, which a trait file does
# not hold.
trait_rows <- function(rows, trait, pedigree) {
  rows <- copy(rows)
  if (!("status_date" %in% names(rows))) {
    birth <- as.IDate(pedigree$birth_date[match(rows$id, pedigree$id)])
    rows[, status_date := as.character(birth + as.integer(round(age * 365.25)))]
    if (!("code" %in% names(rows)) && "status" %in% names(rows)) {
      rows[, code := ifelse(status == 1, "X01", NA_character_)]
    }
  }
  if ("age" %in% names(rows)) rows[, age := NULL]
  if (!("trait" %in% names(rows))) rows[, trait := trait]
  setcolorder(rows, intersect(c("id", "trait", "status", "status_date", "code"), names(rows)))
  rows
}

write_fixture <- function(edit = identity) {
  spec <- edit(fixture_spec())
  dir <- tempfile("study")
  for (sub in c("plan", "data")) dir.create(file.path(dir, sub), recursive = TRUE)
  write_tsv <- function(x, name) fwrite(x, file.path(dir, name), sep = "\t", na = "NA")
  yaml::write_yaml(spec$site, file.path(dir, "site.yaml"))
  yaml::write_yaml(spec$plan, file.path(dir, "plan", "plan.yaml"))
  write_tsv(spec$pedigree, "data/pedigree.tsv")
  write_tsv(spec$traits, "plan/traits.tsv")
  write_tsv(spec$analyses, "plan/analyses.tsv")
  if (!is.null(spec$relative_windows)) {
    write_tsv(spec$relative_windows, "plan/relative_windows.tsv")
  }
  for (name in names(spec$trait_files)) {
    rows <- trait_rows(spec$trait_files[[name]], sub("\\.tsv$", "", name), spec$pedigree)
    write_tsv(rows, file.path("data", name))
  }
  file.path(dir, "site.yaml")
}

# A file of the kit checkout (kit/...), for the tests that read the self-test's inputs.
repo_file <- function(...) file.path(test_path(), "..", "..", "..", ...)

# pedsum takes a few seconds per run, so only the tests about the pedigree run it. The
# others read the fixture's pedigree as pedsum writes it when it finds nothing.
skip_pedsum <- function(path, dir, ...) {
  list(pedigree = read_tsv_text(path)[, multiple_birth_set := NA_character_],
       findings = no_findings())
}

check_fixture <- function(edit = identity, pedsum = FALSE) {
  path <- write_fixture(edit)
  check_inputs(path, file.path(dirname(path), "out"),
               validate = if (pedsum) validate_pedigree else skip_pedsum)
}

# run_step sets data.table's threads and mc.cores for the process; this puts them back when
# the calling test ends, so later test files see the session's settings.
local_threads <- function(env = parent.frame()) {
  withr::local_options(mc.cores = getOption("mc.cores"), .local_envir = env)
  old <- data.table::getDTthreads()
  withr::defer(data.table::setDTthreads(old), envir = env)
}

# Runs `code` in a fresh R with the kit's source loaded, as pedigreegraph's pool can be set
# only once in a process. Returns its output lines.
run_kit_rscript <- function(code) {
  script <- tempfile(fileext = ".R")
  writeLines(c(sprintf("pkgload::load_all(%s, quiet = TRUE)",
                       deparse(normalizePath(test_path("..", "..")))), code), script)
  withr::local_envvar(PEDIGREE_GRAPH_THREADS = NA)
  system2(file.path(R.home("bin"), "Rscript"), script, stdout = TRUE, stderr = TRUE,
          timeout = 120)
}

# The pool is fixed once used; fix it here, so PEDIGREE_GRAPH_THREADS in the shell can't make
# run_step's configure_threads(1) conflict with what an earlier test file committed.
pedigreegraph::configure_threads(1)

codes <- function(result, sev = c("STOP", "WARN")) result$findings[severity %in% sev, code]
