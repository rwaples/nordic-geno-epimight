# The relatives rows each rg curve joins to its probands: all of them, two affected.
rg_links <- function() {
  data.table(index_trait = c("t1", "t2", "t1"), relatives_trait = c("t1", "t2", "t2"),
             relationship = "FS", rows = 5L, affected = 2L)
}

# fh_cases: each stratum's cases among probands with an affected FS relative.
facts_of <- function(rows, affected, fh_cases = c(1L, 1L)) {
  strata <- c("1900", "1925")
  list(strata = data.table(trait = "t1", birth_year = strata),
       relatives = data.table(trait = "t1", relationship = "FS", rows = rows, affected = affected),
       links = data.table(index_trait = "t1", relatives_trait = "t1", relationship = "FS",
                          rows = rows, affected = affected),
       curves = data.table(birth_year = strata, probands = c(5L, 5L, rep(min(affected, 1L), 2)),
                           cases = c(2L, 2L, fh_cases), index_trait = "t1",
                           relatives_trait = rep(c(NA, "t1"), each = 2),
                           relationship = rep(c(NA, "FS"), each = 2)))
}
job_of <- function(kind, status, error = NA_character_) {
  data.table(job = job_id(kind, "t1", "t1", "FS"), kind = kind, index_trait = "t1",
             relatives_trait = "t1", relationship = "FS", status = status, error = error)
}

test_that("an EPIMIGHT stop the cohort table predicts becomes a note", {
  jobs <- job_of("h2", "error", "No probands with at least 1 relative (of kind \"FS\")")
  out <- classify_jobs(jobs, facts_of(10, 0), list(), "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["h2|t1|t1|FS"]], "no proband with a FS relative affected by t1")
})

test_that("an unpredicted EPIMIGHT error stops the run", {
  jobs <- job_of("h2", "error", "something else")
  out <- classify_jobs(jobs, facts_of(10, 3), list(), "birth_year")
  expect_equal(out$findings$code, "epimight_error_unpredicted")
})

test_that("a predicted stop that did not happen stops the run", {
  out <- classify_jobs(job_of("h2", "ok"), facts_of(0, 0), list(), "birth_year")
  expect_equal(out$findings$code, "epimight_prediction_unmet")
})

test_that("a family-history curve with affected relatives but no case is a predicted stop", {
  stop_text <- paste("No proband has a cause-1 event (trait_status 1) for index_trait \"t1\",",
                     "relatives_trait \"t1\" and relatives_kind \"FS\"")
  jobs <- rbind(job_of("cif", "error", stop_text), job_of("h2", "error", stop_text))
  out <- classify_jobs(jobs, facts_of(10, 3, fh_cases = c(0L, 0L)), list(), "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["h2|t1|t1|FS"]],
               "no case of t1 among probands with a FS relative affected by t1")
  # With no affected relative, EPIMIGHT stops before it looks for a case.
  out <- classify_jobs(jobs, facts_of(10, 0, fh_cases = c(0L, 0L)), list(), "birth_year")
  expect_equal(out$findings$code, rep("epimight_error_unpredicted", 2))
})

test_that("a stratum with affected relatives but no case says so", {
  analyses <- data.table(analysis_id = "a", analysis = "h2", trait = "t1", relatives_trait = "t1",
                         relationship = "FS")
  cif <- data.table(birth_year = "1925", age = c(0, 10, 20))
  results <- list(
    `h2|t1|t1|FS` = data.table(birth_year = "1925", age = 20, h2 = 0.4, se = 0.1,
                               sandwich_se = 0.1, sandwich_l95 = 0.2, sandwich_u95 = 0.6),
    `cif|t1` = cif, `cif|t1|t1|FS` = cif,
    `h2_pooled|t1|t1|FS` = data.table(h2 = 0.4, se = 0.1, sandwich_se = 0.1, sandwich_l95 = 0.2,
                                      sandwich_u95 = 0.6, n_strata = 1L)
  )
  block <- h2_block(analyses, facts_of(10, 3, fh_cases = c(0L, 4L)), results, list(),
                    "birth_year")
  expect_equal(block[birth_year == "1900", note],
               "no case of t1 among this stratum's probands with a FS relative affected by t1")
  expect_true(is.na(block[birth_year == "1925", note]))
})

test_that("an empty cohort's analysis keeps a row per stratum and a pooled row, with notes", {
  analyses <- data.table(analysis_id = "a", analysis = "h2", trait = "t1", relatives_trait = "t1",
                         relationship = "FS")
  notes <- list(`h2|t1|t1|FS` = "no FS rows for trait t1",
                `h2_pooled|t1|t1|FS` = "no FS rows for trait t1")
  block <- h2_block(analyses, facts_of(0, 0), list(), notes, "birth_year")
  expect_equal(names(block), h2_columns("birth_year"))
  expect_equal(block$level, c("stratum", "stratum", "pooled"))
  expect_equal(block$birth_year, c("1900", "1925", NA))
  expect_true(all(is.na(block$h2)))
  expect_equal(unique(block$note), "no FS rows for trait t1")
  expect_equal(block$relatedness, rep(0.5, 3))
})

test_that("tables are written with 6 significant digits", {
  path <- tempfile(fileext = ".tsv")
  write_rounded(data.table(x = 0.123456789, n = 3L, s = "a"), path)
  expect_equal(readLines(path), c("x\tn\ts", "0.123457\t3\ta"))
})

test_that("notes join without empty parts", {
  expect_equal(join_notes(c("a", NA, NA), c(NA, "b", NA)), c("a", "b", NA))
  expect_equal(join_notes("a", "b"), "a; b")
})

test_that("a pooled rg with no stratum to pool is NA with a note, whatever EPIMIGHT did", {
  facts <- list(strata = data.table(trait = c("t1", "t2"), birth_year = "1950"),
                relatives = data.table(trait = c("t1", "t2"), relationship = "FS", rows = 5,
                                       affected = 2),
                links = rg_links(),
                curves = data.table(index_trait = c("t1", "t2", "t1", "t2", "t1"),
                                    relatives_trait = c(NA, NA, "t1", "t2", "t2"),
                                    relationship = c(NA, NA, "FS", "FS", "FS"),
                                    birth_year = "1950", probands = 2L, cases = 1L))
  jobs <- data.table(job = job_id("rg_pooled", "t1", "t2", "FS"), kind = "rg_pooled",
                     index_trait = "t1", relatives_trait = "t2", relationship = "FS",
                     status = "ok", error = NA_character_)
  results <- list(`rg|t1|t2|FS` = data.table(birth_year = "1950", rg = NaN, se = NaN))
  out <- classify_jobs(jobs, facts, results, "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["rg_pooled|t1|t2|FS"]], "no stratum with a finite rg and SE to pool")
})

# One stratum with uneven follow-up: the five tables share no single last age. Each h2 table
# ends where its population and family-history CIFs last share an age (85 and 87).
uneven_results <- function() {
  cif <- function(ages) data.table(birth_year = "1950", age = ages)
  h2 <- function(ages, values) data.table(birth_year = "1950", age = ages, h2 = values, se = 0.1)
  list(`cif|t1` = cif(0:85), `cif|t1|t1|FS` = cif(0:86), `cif|t1|t2|FS` = cif(0:83),
       `cif|t2` = cif(0:90), `cif|t2|t2|FS` = cif(0:87),
       `h2|t1|t1|FS` = h2(84:85, c(0.5, 0.6)),
       `h2|t2|t2|FS` = h2(86:87, c(0.3, 0.4)))
}

test_that("rg reads each input at its own last age, as EPIMIGHT does", {
  at <- rg_ages(uneven_results(), "t1", "t2", "FS", "birth_year")
  expect_equal(as.list(at[, .(age_kc, age_kf, age_h2_t1, age_h2_t2)]),
               list(age_kc = 83L, age_kf = 90L, age_h2_t1 = 85L, age_h2_t2 = 87L))
  expect_equal(c(at$h2_index_at_age, at$h2_relatives_at_age), c(0.6, 0.4))
})

test_that("rg reads no h2 before its table end, so a stratum dropped there has no rg", {
  results <- uneven_results()
  results[["cif|t2|t2|FS"]] <- data.table(birth_year = "1950", age = 0:88)
  expect_equal(nrow(rg_ages(results, "t1", "t2", "FS", "birth_year")), 0)
  jobs <- data.table(job = job_id("rg", "t1", "t2", "FS"), kind = "rg", index_trait = "t1",
                     relatives_trait = "t2", relationship = "FS", status = "error",
                     error = paste("No stratum of the h2 for trait \"t2\" has a usable h2 at the",
                                   "end of its h2 table"))
  facts <- list(strata = data.table(trait = c("t1", "t2"), birth_year = "1950"),
                relatives = data.table(trait = c("t1", "t2"), relationship = "FS", rows = 5,
                                       affected = 2),
                links = rg_links(),
                curves = data.table(index_trait = c("t1", "t2", "t1", "t2", "t1"),
                                    relatives_trait = c(NA, NA, "t1", "t2", "t2"),
                                    relationship = c(NA, NA, "FS", "FS", "FS"),
                                    birth_year = "1950", probands = 2L, cases = 1L))
  out <- classify_jobs(jobs, facts, results, "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["rg|t1|t2|FS"]],
               "no stratum of t2 has a usable h2 at the end of its h2 table")
})

test_that("a stratum whose rg EPIMIGHT drops as not finite is a note, not a mismatch", {
  results <- uneven_results()
  results[["rg|t1|t2|FS"]] <- data.table(birth_year = character(), age_kc = numeric(),
                                         age_kf = numeric(), age_h2_t1 = numeric(),
                                         age_h2_t2 = numeric(), rg = numeric(), se = numeric(),
                                         sandwich_se = numeric(), sandwich_l95 = numeric(),
                                         sandwich_u95 = numeric(), rhh = numeric(),
                                         rhh_sandwich_se = numeric())
  jobs <- data.table(job = job_id("rg", "t1", "t2", "FS"), kind = "rg", index_trait = "t1",
                     relatives_trait = "t2", relationship = "FS", status = "ok",
                     error = NA_character_)
  facts <- list(strata = data.table(trait = c("t1", "t2"), birth_year = "1950"),
                relatives = data.table(trait = c("t1", "t2"), relationship = "FS", rows = 5,
                                       affected = 2),
                links = rg_links(),
                curves = data.table(index_trait = c("t1", "t2", "t1", "t2", "t1"),
                                    relatives_trait = c(NA, NA, "t1", "t2", "t2"),
                                    relationship = c(NA, NA, "FS", "FS", "FS"),
                                    birth_year = "1950", probands = 2L, cases = 1L))
  out <- classify_jobs(jobs, facts, results, "birth_year")
  expect_equal(nrow(out$findings), 0)
  results[["rg_pooled|t1|t2|FS"]] <- data.table(rg = NA_real_, se = NA_real_)
  analysis <- data.table(analysis_id = "b", analysis = "rg", trait = "t1", relatives_trait = "t2",
                         relationship = "FS")
  notes <- list(`rg_pooled|t1|t2|FS` = NOTES$no_poolable_rg)
  block <- rg_block(analysis, facts, results, notes, "birth_year", out$ages)
  expect_equal(block[level == "stratum", note], "rg not finite at its read ages")
})

test_that("a curve without a relatives link is a kit error, not a silent fallback", {
  facts <- facts_of(10, 3)
  facts$links <- facts$links[0]
  expect_error(curve_cause(facts, "t1", "t1", "FS"), "no relatives link for t1, t1 and FS")
})

test_that("rg ages that differ from EPIMIGHT's stop the run", {
  results <- uneven_results()
  rg <- function(age_kc) {
    data.table(birth_year = "1950", age_kc = age_kc, age_kf = 90, age_h2_t1 = 85, age_h2_t2 = 87,
               rg = 0.8, se = 0.1)
  }
  jobs <- data.table(job = job_id("rg", "t1", "t2", "FS"), kind = "rg", index_trait = "t1",
                     relatives_trait = "t2", relationship = "FS", status = "ok",
                     error = NA_character_)
  facts <- list(strata = data.table(trait = c("t1", "t2"), birth_year = "1950"),
                relatives = data.table(trait = c("t1", "t2"), relationship = "FS", rows = 5,
                                       affected = 2),
                links = rg_links(),
                curves = data.table(index_trait = c("t1", "t2", "t1", "t2", "t1"),
                                    relatives_trait = c(NA, NA, "t1", "t2", "t2"),
                                    relationship = c(NA, NA, "FS", "FS", "FS"),
                                    birth_year = "1950", probands = 2L, cases = 1L))
  results[["rg|t1|t2|FS"]] <- rg(83)
  expect_equal(nrow(classify_jobs(jobs, facts, results, "birth_year")$findings), 0)
  results[["rg|t1|t2|FS"]] <- rg(85)
  expect_equal(classify_jobs(jobs, facts, results, "birth_year")$findings$code,
               "rg_age_rebuild_mismatch")
})

test_that("an rg row spans its four read ages and gives the h2 at each", {
  results <- uneven_results()
  rhh <- data.table(rhh = 0.3, rhh_se = 0.05, rhh_sandwich_se = 0.06)
  results[["rg|t1|t2|FS"]] <- data.table(birth_year = "1950", age_kc = 83, age_kf = 90,
                                         age_h2_t1 = 85, age_h2_t2 = 87, rg = 0.8, se = 0.1,
                                         sandwich_se = 0.1, sandwich_l95 = 0.6,
                                         sandwich_u95 = 1, rhh)
  results[["rg_pooled|t1|t2|FS"]] <- data.table(rg = 0.8, se = 0.1, sandwich_se = 0.1,
                                                sandwich_l95 = 0.6, sandwich_u95 = 1, rhh)
  analysis <- data.table(analysis_id = "b", analysis = "rg", trait = "t1", relatives_trait = "t2",
                         relationship = "FS")
  facts <- list(strata = data.table(trait = "t1", birth_year = "1950"))
  ages <- list(`rg|t1|t2|FS` = rg_ages(results, "t1", "t2", "FS", "birth_year"))
  block <- rg_block(analysis, facts, results, list(), "birth_year", ages)
  expect_equal(block$age_min, c(83, 83))
  expect_equal(block$age_max, c(90, 90))
  expect_equal(block[level == "stratum", .(h2_index_at_age, h2_relatives_at_age)],
               data.table(h2_index_at_age = 0.6, h2_relatives_at_age = 0.4))
})

test_that("an h2 stratum whose table-end row was dropped has no h2, a note, and no pool share", {
  analyses <- data.table(analysis_id = "a", analysis = "h2", trait = "t1", relatives_trait = "t1",
                         relationship = "FS")
  cif <- data.table(birth_year = c("1900", "1925"), age = rep(c(0, 10, 20), each = 2))
  results <- list(
    `h2|t1|t1|FS` = data.table(birth_year = c("1900", "1925", "1925"), age = c(10, 10, 20),
                               h2 = c(0.3, 0.2, 0.4), se = 0.1, sandwich_se = c(NA, NA, 0.1),
                               sandwich_l95 = c(NA, NA, 0.2), sandwich_u95 = c(NA, NA, 0.6)),
    `cif|t1` = cif, `cif|t1|t1|FS` = cif,
    `h2_pooled|t1|t1|FS` = data.table(h2 = 0.4, se = 0.1, sandwich_se = 0.1, sandwich_l95 = 0.2,
                                      sandwich_u95 = 0.6, n_strata = 1L)
  )
  block <- h2_block(analyses, facts_of(10, 3, fh_cases = c(2L, 4L)), results, list(),
                    "birth_year")
  early <- block[birth_year == "1900"]
  expect_true(is.na(early$h2))
  expect_equal(early$n_strata, 0L)
  expect_match(early$note, "^no usable h2 at age 20, the last age the CIFs share")
  expect_equal(block[birth_year == "1925", .(h2, age_max, n_strata)],
               data.table(h2 = 0.4, age_max = 20, n_strata = 1L))
  expect_true(is.na(block[birth_year == "1925", note]))
  expect_equal(block[level == "pooled", note], "1 of 2 strata did not enter the pool")
  # The pool reads table ends too: with no usable row there, EPIMIGHT's stop is predicted.
  results[["h2|t1|t1|FS"]] <- results[["h2|t1|t1|FS"]][age < 20]
  stop_text <- "No stratum has a usable h2 with a positive SE at the end of its h2 table"
  jobs <- job_of("h2_pooled", "error", stop_text)
  out <- classify_jobs(jobs, facts_of(10, 3, fh_cases = c(2L, 4L)), results, "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["h2_pooled|t1|t1|FS"]], NOTES$no_poolable_stratum)
})

test_that("a cross curve with no relatives row of an index trait proband is predicted", {
  cohort <- data.table(trait = c("t1", "t2", "t2"), person_id = c("a", "b", "c"),
                       relatives_kind = "FS", relatives_n = 1L, relatives_n_trait = 1L)
  curves <- data.table(index_trait = c("t1", "t2", "t2"), relatives_trait = c("t2", "t2", NA),
                       relationship = c("FS", "FS", NA))
  links <- curve_links(cohort, curves)
  expect_equal(links$rows, c(0L, 2L))
  facts <- list(relatives = data.table(trait = "t2", relationship = "FS", rows = 2L,
                                       affected = 2L),
                links = links,
                curves = data.table(index_trait = "t1", relatives_trait = NA, relationship = NA,
                                    birth_year = "1950", probands = 1L, cases = 1L))
  expect_equal(curve_cause(facts, "t1", "t2", "FS")$code, "no_proband_relative_rows")
  stop_text <- "No proband of trait \"t1\" has a row for trait \"t2\" and relationship kind \"FS\""
  expect_true(grepl(STOP_MESSAGES[["no_proband_relative_rows"]], stop_text, fixed = TRUE))
})

test_that("a trait with no case is a predicted stop of its CIFs with and without relatives", {
  inputs <- check_fixture(function(s) {
    s$trait_files$t2.tsv[, status := 0]
    s
  })$inputs
  stratify <- stratum_columns(inputs$study$stratify)
  built <- build_cohort(inputs)
  jobs <- plan_relatives_jobs(inputs$analyses, stratify)
  ran <- NULL
  utils::capture.output(ran <- run_relatives_jobs(
    built$relatives_n, jobs, list(runs = 1L, threads = 1L, total = 1L), stratify
  ))
  jobs[, `:=`(status = vapply(ran, `[[`, "", "status"), error = vapply(ran, `[[`, "", "error"))]
  expect_equal(jobs[status == "error", index_trait], rep("t2", nrow(RELATIONSHIPS)))
  facts <- cohort_facts(built$cohort, stratify, plan_jobs(inputs$analyses, stratify))
  out <- classify_jobs(jobs, facts, list(), stratify)
  expect_equal(nrow(out$findings), 0)
  expect_equal(unique(unlist(out$notes[jobs[index_trait == "t2", job]])), "no case of t2")
  results <- stats::setNames(lapply(ran, `[[`, "result"), jobs$job)
  rows <- relatives_cif_rows(jobs, results, stratify)
  expect_equal(names(rows), cif_columns(stratify))
  expect_equal(unique(rows[, .(analysis_id, index_trait, relatives_trait)]),
               data.table(analysis_id = NA_character_, index_trait = "t1", relatives_trait = "t1"))
  expect_setequal(rows$cohort, unname(RELATIVES_COHORTS))
})

test_that("a trait with no proband rows is EPIMIGHT's no-proband stop", {
  facts <- facts_of(10, 3)
  facts$curves <- facts$curves[0]
  jobs <- job_of("h2", "error", "No proband TTE data found for trait t1")
  out <- classify_jobs(jobs, facts, list(), "birth_year")
  expect_equal(nrow(out$findings), 0)
  expect_equal(out$notes[["h2|t1|t1|FS"]], "no proband with rows for t1")
})

test_that("a dead pooled-rg fork or worker stops the run even when there is nothing to pool", {
  facts <- list(strata = data.table(trait = c("t1", "t2"), birth_year = "1950"),
                relatives = data.table(trait = c("t1", "t2"), relationship = "FS", rows = 5,
                                       affected = 2),
                links = rg_links(),
                curves = data.table(index_trait = c("t1", "t2", "t1", "t2", "t1"),
                                    relatives_trait = c(NA, NA, "t1", "t2", "t2"),
                                    relationship = c(NA, NA, "FS", "FS", "FS"),
                                    birth_year = "1950", probands = 2L, cases = 1L))
  results <- list(`rg|t1|t2|FS` = data.table(birth_year = "1950", rg = NaN, se = NaN))
  for (error in c(FORK_FAILED, WORKER_FAILED)) {
    jobs <- data.table(job = job_id("rg_pooled", "t1", "t2", "FS"), kind = "rg_pooled",
                       index_trait = "t1", relatives_trait = "t2", relationship = "FS",
                       status = "error", error = paste0(error, ": no result returned"))
    out <- classify_jobs(jobs, facts, results, "birth_year")
    expect_equal(out$findings$code, "epimight_error_unpredicted")
  }
})

test_that("rg rows carry EPIMIGHT's rhh, its SEs and interval, noting a missing sandwich SE", {
  results <- uneven_results()
  rhh_cols <- function(se) {
    list(rhh = 0.3, rhh_se = 0.05, rhh_l95 = 0.2, rhh_u95 = 0.4, rhh_sandwich_se = se,
         rhh_sandwich_l95 = 0.25, rhh_sandwich_u95 = 0.35)
  }
  results[["rg|t1|t2|FS"]] <- data.table(birth_year = "1950", age_kc = 83, age_kf = 90,
                                         age_h2_t1 = 85, age_h2_t2 = 87, rg = 0.8, se = 0.1,
                                         sandwich_se = 0.1, sandwich_l95 = 0.6,
                                         sandwich_u95 = 1, as.data.table(rhh_cols(NA_real_)))
  results[["rg_pooled|t1|t2|FS"]] <- data.table(rg = 0.8, se = 0.1, sandwich_se = 0.1,
                                                sandwich_l95 = 0.6, sandwich_u95 = 1,
                                                as.data.table(rhh_cols(0.06)))
  analysis <- data.table(analysis_id = "b", analysis = "rg", trait = "t1", relatives_trait = "t2",
                         relationship = "FS")
  facts <- list(strata = data.table(trait = "t1", birth_year = "1950"))
  ages <- list(`rg|t1|t2|FS` = rg_ages(results, "t1", "t2", "FS", "birth_year"))
  block <- rg_block(analysis, facts, results, list(), "birth_year", ages)
  expect_equal(names(block), rg_columns("birth_year"))
  # rhh is EPIMIGHT's, not recomputed from rg and the h2 values (0.8 * sqrt(0.6 * 0.4)).
  expect_equal(block$rhh, c(0.3, 0.3))
  expect_equal(block$rhh_se_native, c(0.05, 0.05))
  expect_equal(block$rhh_se_sandwich, c(NA, 0.06))
  expect_equal(block$rhh_l95_sandwich, c(0.25, 0.25))
  expect_equal(block$rhh_u95_sandwich, c(0.35, 0.35))
  expect_equal(block[level == "stratum", note], NOTES$rhh_sandwich_missing)
  expect_true(is.na(block[level == "pooled", note]))
  # Without rhh's sandwich columns, rg_block stops rather than noting every rhh.
  results[["rg|t1|t2|FS"]][, rhh_sandwich_se := NULL]
  expect_error(rg_block(analysis, facts, results, list(), "birth_year", ages),
               "has no rhh_sandwich_se")
})
