test_that("the cohort table matches make_epimight_tte on every rule case", {
  study <- repo_file("selftest", "cohort_cases", "site.yaml")
  expected_path <- repo_file("selftest", "expected", "cohort_cases.tsv.gz")
  skip_if_not(file.exists(study) && file.exists(expected_path), "not run from the repository")
  checked <- check_inputs(study, tempfile("check"))
  expect_equal(codes(checked, "STOP"), character())
  cohort <- strata_out(build_cohort(checked$inputs)$cohort, checked$inputs$study$stratify)
  expected <- as.data.table(utils::read.delim(gzfile(expected_path),
                                              colClasses = c(person_id = "character")))
  key <- c("trait", "relatives_kind", "person_id")
  setkeyv(cohort, key)
  setkeyv(expected, key)
  expect_equal(nrow(cohort), nrow(expected))
  expect_equal(cohort, expected[, names(cohort), with = FALSE], ignore_attr = TRUE)
})

rule_of <- function(...) {
  defaults <- list(min_followup = NA_real_, max_followup = NA_real_, trait2 = NA_character_,
                   exclude_trait2 = "none", trait2_window = NA_real_,
                   trait2_window_type = "within", trait2_action = "exclude",
                   filter_relatives = FALSE)
  as.data.table(utils::modifyList(defaults, list(...)))
}
end <- as.IDate("2020-01-01")
people <- function(age, status = 1L, born = "1950-01-01") {
  data.table(id = paste0("i", seq_along(age)), status = as.integer(status), age = age,
             birth_date = as.IDate(born))
}

test_that("max_followup censors events after the window and keeps those at it", {
  d <- people(c(19.9, 20, 20.1), status = c(1, 2, 1))
  out <- apply_rules(d, rule_of(max_followup = 20), NULL, end)$probands
  expect_equal(out$status, c(1L, 2L, 0L))
  expect_equal(out$age, c(19.9, 20, 20))
})

test_that("a window removes people born too late to be observed for it", {
  born <- as.IDate(c("1999-12-31", "2000-01-02"))
  d <- people(c(5, 5), born = born)
  out <- apply_rules(d, rule_of(max_followup = 20), NULL, end)
  expect_equal(out$probands$id, "i1")
  expect_equal(out$log[rule == "max_followup: born too late, removed", people], 1L)
  expect_equal(apply_rules(d, rule_of(min_followup = 20), NULL, end)$probands$id, "i1")
})

test_that("trait2 at the same age counts as before", {
  d <- people(c(30, 30, 30))
  onsets <- data.table(id = c("i1", "i2"), age = c(30, 30.5))
  before <- apply_rules(d, rule_of(trait2 = "x", exclude_trait2 = "before"), onsets, end)
  expect_equal(before$probands$id, c("i2", "i3"))
  after <- apply_rules(d, rule_of(trait2 = "x", exclude_trait2 = "after"), onsets, end)
  expect_equal(after$probands$id, c("i1", "i3"))
})

test_that("trait2 windows are inclusive: within <= w, at_least >= w", {
  d <- people(c(30, 30, 30))
  onsets <- data.table(id = c("i1", "i2", "i3"), age = c(28, 28.5, 25))
  within <- rule_of(trait2 = "x", exclude_trait2 = "before", trait2_window = 2)
  expect_equal(apply_rules(d, within, onsets, end)$probands$id, "i3")
  at_least <- rule_of(trait2 = "x", exclude_trait2 = "before", trait2_window = 2,
                      trait2_window_type = "at_least")
  expect_equal(apply_rules(d, at_least, onsets, end)$probands$id, "i2")
})

test_that("competing recodes to status 2 at the trait2 onset", {
  d <- people(c(30, 40), status = c(1, 0))
  onsets <- data.table(id = c("i1", "i2"), age = c(25, 35))
  rule <- rule_of(trait2 = "x", exclude_trait2 = "before", trait2_action = "competing")
  out <- apply_rules(d, rule, onsets, end)$probands
  expect_equal(out$status, c(2L, 2L))
  expect_equal(out$age, c(25, 35))
})

test_that("trait2 onsets after max_followup are ignored", {
  d <- people(c(50))
  onsets <- data.table(id = "i1", age = 25)
  rule <- rule_of(max_followup = 20, trait2 = "x", exclude_trait2 = "any")
  expect_equal(nrow(apply_rules(d, rule, onsets, end)$probands), 1L)
})

test_that("relatives come from the file, or from the probands with filter_relatives", {
  rows <- people(c(30, 60), status = c(1, 1))[, ped_row := c(4L, 7L)]
  probands <- rows[1]
  expect_equal(nrow(relatives_status(rows, probands, rule_of(), NA, end)), 2L)
  expect_equal(nrow(relatives_status(rows, probands, rule_of(filter_relatives = TRUE), NA, end)),
               1L)
  windowed <- relatives_status(rows, probands, rule_of(), 50, end)
  expect_equal(windowed$relative_status, c(1L, 0L))
})

# A person's relatives of one relationship, by id, from relative_pairs' pedigree rows.
relatives_of <- function(pairs, ids, person, rel) {
  p <- pairs[[rel]]
  sort(ids[p$relative[p$person == match(person, ids)]])
}

test_that("vertical relationships count only the person's elders", {
  p <- fixture_spec()$pedigree[, multiple_birth_set := NA_character_]
  pairs <- relative_pairs(p, c("PO", "Av", "1G", "FS", "1C"), TRUE)$pairs
  of <- function(person, rel) relatives_of(pairs, p$id, person, rel)
  expect_equal(of("c1", "PO"), c("p1", "p2"))
  expect_equal(of("p1", "PO"), c("gp1", "gp2"))
  expect_equal(of("c1", "Av"), "p3")
  expect_equal(of("c4", "Av"), "p1")
  expect_equal(of("c1", "1G"), c("gp1", "gp2"))
  expect_equal(of("gp1", "1G"), character())
  expect_equal(of("c1", "FS"), c("c2", "c3"))
  expect_equal(of("c1", "1C"), c("c4", "c5", "c6"))
  expect_equal(of("c4", "1C"), c("c1", "c2", "c3"))
})

test_that("same-sex members of one multiple-birth set are not each other's FS", {
  # Triplets c1 (M), c2 (F), c3 (M); twins c4 (F), c5 (M); c6 (F) a single birth.
  p <- fixture_spec()$pedigree[, multiple_birth_set := c(rep(NA, 6), "1", "1", "1", "2", "2", NA)]
  pairs <- relative_pairs(p, c("FS", "1C"), TRUE)$pairs
  of <- function(person, rel) relatives_of(pairs, p$id, person, rel)
  expect_equal(of("c1", "FS"), "c2")
  expect_equal(of("c2", "FS"), c("c1", "c3"))
  expect_equal(of("c4", "FS"), c("c5", "c6"))
  expect_equal(of("c6", "FS"), c("c4", "c5"))
  expect_equal(of("c1", "1C"), c("c4", "c5", "c6"))
  expect_error(relative_pairs(fixture_spec()$pedigree, "FS", TRUE), "rerun the check step")
})

test_that("a multiple-birth pair with an unknown sex is not FS", {
  p <- fixture_spec()$pedigree[, multiple_birth_set := c(rep(NA, 9), "2", "2", NA)]
  p[id == "c5", sex := 0]
  pairs <- relative_pairs(p, "FS", TRUE)$pairs
  expect_equal(relatives_of(pairs, p$id, "c4", "FS"), "c6")
})

# Three mothers with two children each: by two known fathers, by a known and an unknown
# father, and by two unknown fathers; and the same through three fathers. Every known
# parent has a row.
half_sib_families <- function() {
  data.table(
    id = c("mum_known", "mum_one", "mum_none", "dad_k1", "dad_k2", "dad_o",
           "mat_known1", "mat_known2", "mat_one1", "mat_one2", "mat_none1", "mat_none2",
           "dad_known", "dad_one", "dad_none", "mum_k1", "mum_k2", "mum_o",
           "pat_known1", "pat_known2", "pat_one1", "pat_one2", "pat_none1", "pat_none2"),
    mother = c(rep(NA, 6), rep(c("mum_known", "mum_one", "mum_none"), each = 2),
               rep(NA, 6), "mum_k1", "mum_k2", "mum_o", NA, NA, NA),
    father = c(rep(NA, 6), "dad_k1", "dad_k2", "dad_o", NA, NA, NA,
               rep(NA, 6), rep(c("dad_known", "dad_one", "dad_none"), each = 2)),
    sex = c(2, 2, 2, 1, 1, 1, rep(1:2, 3), 1, 1, 1, 2, 2, 2, rep(1:2, 3)),
    birth_date = rep(c(rep("1930-06-01", 6), rep(c("1960-03-01", "1963-03-01"), 3)), 2)
  )
}
# Each pair of one relationship once, as "a-b" with the two ids in order.
pair_names <- function(related, ids, rel) {
  p <- related$pairs[[rel]]
  a <- ids[p$person]
  b <- ids[p$relative]
  sort(unique(paste(pmin(a, b), pmax(a, b), sep = "-")))
}

test_that("half sibs count only when both have a known mother and father, unless turned off", {
  p <- half_sib_families()[, multiple_birth_set := NA_character_]
  rels <- c("HS", "mHS", "pHS")
  maternal <- c("mat_known1-mat_known2", "mat_one1-mat_one2", "mat_none1-mat_none2")
  paternal <- gsub("mat_", "pat_", maternal)
  on <- relative_pairs(p, rels, TRUE)
  expect_equal(pair_names(on, p$id, "mHS"), maternal[1])
  expect_equal(pair_names(on, p$id, "pHS"), paternal[1])
  expect_equal(pair_names(on, p$id, "HS"), sort(c(maternal[1], paternal[1])))
  expect_equal(on$half_sibs, data.table(relationship = rels, pairs_kept = c(2L, 1L, 1L),
                                        pairs_dropped = c(4L, 2L, 2L)))
  off <- relative_pairs(p, rels, FALSE)
  expect_equal(pair_names(off, p$id, "mHS"), sort(maternal))
  expect_equal(pair_names(off, p$id, "pHS"), sort(paternal))
  expect_equal(pair_names(off, p$id, "HS"), sort(c(maternal, paternal)))
  expect_equal(off$half_sibs, data.table(relationship = rels, pairs_kept = c(6L, 3L, 3L),
                                         pairs_dropped = 0L))
  expect_equal(nrow(relative_pairs(p, "FS", TRUE)$half_sibs), 0L)
})

test_that("pedsum finds a twin pair and a triplet set, and the cohort keeps them as probands", {
  checked <- check_fixture(function(s) {
    triplets <- c("1950-02-01", "1950-02-02", "1950-02-02")
    s$pedigree[id %in% c("c1", "c2", "c3"), birth_date := triplets]
    s$pedigree[id %in% c("c4", "c5"), birth_date := "1951-05-01"]
    s
  }, pedsum = TRUE)
  expect_equal(codes(checked, "STOP"), character())
  sets <- checked$inputs$pedigree[!is.na(multiple_birth_set), .N, by = multiple_birth_set]
  expect_setequal(sets$N, c(3L, 2L))
  cohort <- build_cohort(checked$inputs)$cohort[trait == "t1"]
  expect_setequal(cohort$person_id, paste0("c", 1:6))
  # Only the boy-girl pairs stay FS: c1-c2 and c2-c3 of the triplets, and the twins c4-c5.
  expect_equal(cohort[order(person_id), relatives_n], c(1L, 2L, 1L, 2L, 2L, 2L))
})

test_that("only relatives with a trait-file row count", {
  inputs <- check_fixture()$inputs
  cohort <- build_cohort(inputs)$cohort
  # c1-c3's parents and c4-c6's parents have no rows, so FS counts only siblings.
  expect_equal(cohort[trait == "t1" & person_id == "c1", relatives_n], 2L)
  expect_equal(cohort[trait == "t1" & person_id == "c1", relatives_n_trait], 0L)
  expect_equal(cohort[trait == "t1" & person_id == "c2", relatives_n_trait], 1L)
  expect_equal(nrow(cohort), 12L)
})

test_that("a stratify column named like a variable of the cohort step's changes nothing", {
  baseline <- build_cohort(check_fixture()$inputs)
  # `rel` is the relationship cohort_parts is building, `counts` its relatives' counts.
  built <- build_cohort(check_fixture(function(s) {
    s$plan$stratify <- list("birth_year", "rel", "counts")
    s$pedigree[, `:=`(rel = "x", counts = "y")]
    s
  })$inputs)
  expect_equal(unique(built$cohort$relatives_kind), "FS")
  expect_equal(built$cohort[, !c("stratum_2", "stratum_3")], baseline$cohort)
  expect_equal(built$relatives_n[, !c("stratum_2", "stratum_3")], baseline$relatives_n)
})

test_that("relatives_n counts every relationship, though the cohort table has the analyses' only", {
  built <- build_cohort(check_fixture()$inputs)
  expect_equal(unique(built$cohort$relatives_kind), "FS")
  counts <- built$relatives_n
  expect_equal(names(counts), c("person_id", "trait", "trait_status", "trait_age", "stratum_1",
                                RELATIVES_N_COLUMNS))
  expect_equal(counts[, .(person_id, trait, trait_status, trait_age, stratum_1, relatives_n_FS)],
               built$cohort[, .(person_id, trait, trait_status, trait_age, stratum_1,
                                relatives_n_FS = relatives_n)])
  # Each proband's three first cousins have rows; no parent, aunt or grandparent has one.
  expect_equal(unique(counts$relatives_n_1C), 3L)
  expect_equal(unique(counts[, c(relatives_n_PO, relatives_n_Av, relatives_n_1G)]), 0L)
  # Coverage has a row for every relationship with a pair; the fixture has no half sibs.
  expect_setequal(built$coverage$relationship, c("PO", "FS", "Av", "1G", "1C"))
})

test_that("relatives_n matches the cohort table's relatives_n for each of the eight", {
  study <- repo_file("selftest", "cohort_cases", "site.yaml")
  skip_if_not(file.exists(study), "not run from the repository")
  inputs <- check_inputs(study, tempfile("check"), validate = skip_pedsum)$inputs
  expect_setequal(inputs$analyses$relationship, RELATIONSHIPS$relationship)
  built <- build_cohort(inputs)
  proband <- c("person_id", "trait", "trait_status", "trait_age",
               stratum_columns(inputs$study$stratify))
  long <- melt(built$relatives_n, id.vars = proband, measure.vars = RELATIVES_N_COLUMNS,
               variable.name = "relatives_kind", value.name = "relatives_n",
               variable.factor = FALSE)
  long[, relatives_kind := sub("^relatives_n_", "", relatives_kind)]
  key <- c("trait", "relatives_kind", "person_id")
  expect_equal(setkeyv(long, key), setkeyv(built$cohort[, names(long), with = FALSE], key))
})

test_that("relatives coverage counts a relative missing from the trait's own file", {
  inputs <- check_fixture(function(s) {
    s$trait_files$t2.tsv <- s$trait_files$t2.tsv[id != "c3"]
    s
  })$inputs
  coverage <- build_cohort(inputs)$coverage[relationship == "FS"]
  # c3 is in t1's file only: lost as c1's and c2's sibling for t2, not for t1.
  expect_equal(coverage[, .(lost = sum(relative_no_trait_row)), keyby = trait]$lost, c(0L, 2L))
})

test_that("people with no trait-file row still link relatives (#1)", {
  inputs <- check_fixture(function(s) {
    rels <- c("1C", "Av", "1G")
    s$analyses <- data.table(analysis_id = paste0("h2_t1_", rels), analysis = "h2",
                             trait = "t1", relatives_trait = "t1", relationship = rels)
    s
  })$inputs
  # The grandparents and parents that join the two sibships are in the pedigree only.
  linkers <- c("gp1", "gp2", "p1", "p2", "p3", "p4")
  expect_true(all(linkers %in% inputs$pedigree$id))
  expect_false(any(linkers %in% inputs$population))
  cohort <- build_cohort(inputs)$cohort[trait == "t1"]
  of <- function(rel) cohort[relatives_kind == rel][order(person_id)]
  # Every proband has three first cousins through them, and c1 and c4 are each the one case.
  expect_equal(of("1C")$relatives_n, rep(3L, 6))
  expect_equal(of("1C")$relatives_n_trait, rep(1L, 6))
  # The aunts, uncles and grandparents are found but have no row, so none count.
  pairs <- relative_pairs(inputs$pedigree, c("Av", "1G"), TRUE)$pairs
  ids <- inputs$pedigree$id
  expect_setequal(c(relatives_of(pairs, ids, "c1", "Av"), relatives_of(pairs, ids, "c1", "1G")),
                  c("p3", "gp1", "gp2"))
  expect_equal(of("Av")$relatives_n, rep(0L, 6))
  expect_equal(of("1G")$relatives_n, rep(0L, 6))
  # The coverage says so: each relationship's pairs and the relatives without a row.
  coverage <- build_cohort(inputs)$coverage[trait == "t1" & relationship %in% c("1C", "1G", "Av")]
  expect_equal(coverage$relationship, c("1C", "1G", "Av"))
  expect_equal(coverage$relative_birth_decade, c(1950L, 1900L, 1920L))
  expect_equal(coverage$pairs, c(18L, 12L, 6L))
  expect_equal(coverage$relative_no_trait_row, c(0L, 12L, 6L))
})

test_that("a trait with no probands left stops the cohort step, even when no trait has any", {
  for (min_followup in list(c("90", NA), c("90", "90"))) {
    path <- write_fixture(function(s) {
      s$traits[, min_followup := min_followup]
      s
    })
    out <- tempfile("out")
    dir <- begin_step(out, "check")
    capture.output(checked <- run_check(path, out, dir))
    expect_true(checked)
    finish_step(out, "check")
    dir <- begin_step(out, "cohort")
    expect_output(expect_false(run_cohort(path, out, dir)), "trait_no_probands")
    expect_equal(fread(file.path(dir, "findings.tsv"))$code, "trait_no_probands")
    expect_false(file.exists(file.path(dir, "cohort.tsv")))
  }
})

test_that("the cohort step writes the table part by part, as one sorted table", {
  # Listed out of order, so the parts must come sorted by trait and relationship.
  path <- write_fixture(function(s) {
    s$analyses <- data.table(analysis_id = c("h2_t2_PO", "h2_t1_FS", "rg_t1_t2_FS"),
                             analysis = c("h2", "h2", "rg"), trait = c("t2", "t1", "t1"),
                             relatives_trait = c("t2", "t1", "t2"),
                             relationship = c("PO", "FS", "FS"))
    s
  })
  out <- tempfile("out")
  dir <- begin_step(out, "check")
  capture.output(checked <- run_check(path, out, dir))
  expect_true(checked)
  finish_step(out, "check")
  dir <- begin_step(out, "cohort")
  expect_output(expect_true(run_cohort(path, out, dir)),
                "cohort: 24 rows, 2 traits x 2 relationships")
  cohort <- build_cohort(readRDS(file.path(step_dir(out, "check"), "inputs.rds")))$cohort
  expect_equal(cohort, setorderv(copy(cohort), c("trait", "relatives_kind", "person_id")))
  lines_of <- function(d, ...) {
    f <- tempfile(fileext = ".tsv")
    fwrite(d, f, sep = "\t", na = "NA", ...)
    readLines(f)
  }
  # On disk the stratify columns have the plan's names.
  expect_equal(readLines(file.path(dir, "cohort.tsv")),
               lines_of(strata_out(cohort, "birth_year"), quote = FALSE))
  expect_equal(readLines(file.path(dir, "cohort_summary.tsv")),
               lines_of(strata_out(cohort_summary(cohort, "stratum_1"), "birth_year")))
})

test_that("the cohort step writes the half-sib pairs it kept and dropped, and run.yaml has them", {
  path <- write_fixture(function(s) {
    s$pedigree <- rbind(s$pedigree, half_sib_families())
    s$analyses <- data.table(analysis_id = c("h2_t1_HS", "h2_t1_mHS"), analysis = "h2",
                             trait = "t1", relatives_trait = "t1", relationship = c("HS", "mHS"))
    s
  })
  out <- tempfile("out")
  dir <- begin_step(out, "check")
  capture.output(checked <- run_check(path, out, dir, validate = skip_pedsum))
  expect_true(checked)
  finish_step(out, "check")
  dir <- begin_step(out, "cohort")
  # Every half-sib relationship is built (for the CIFs with and without relatives), so pHS
  # is reported too.
  expect_output(expect_true(run_cohort(path, out, dir)),
                paste("half_sibs_need_both_parents true: HS 2 kept, 4 dropped; mHS 1 kept,",
                      "2 dropped; pHS 1 kept, 2 dropped"))
  expect_equal(fread(file.path(dir, "half_sib_pairs.tsv")),
               data.table(relationship = c("HS", "mHS", "pHS"), pairs_kept = c(2L, 1L, 1L),
                          pairs_dropped = c(4L, 2L, 2L)))
  # run.yaml as the tables step writes it, with no EPIMIGHT call and no result.
  inputs <- readRDS(file.path(step_dir(out, "check"), "inputs.rds"))
  epimight <- list(jobs = data.table(status = character(), sandwich_batch_size = integer(),
                                     sandwich_passes = integer()), wall_seconds = 0)
  tables <- list(h2 = data.table(h2 = numeric()), rg = data.table(rg = numeric()),
                 cif = data.table())
  run <- yaml::yaml.load(yaml::as.yaml(run_record(out, inputs, epimight, tables)))
  expect_true(run$settings$half_sibs_need_both_parents)
  expect_equal(run$half_sib_pairs, list(HS = list(kept = 2L, dropped = 4L),
                                        mHS = list(kept = 1L, dropped = 2L),
                                        pHS = list(kept = 1L, dropped = 2L)))
  # Off, the cohort keeps every pair.
  inputs$study$half_sibs_need_both_parents <- FALSE
  expect_equal(build_cohort(inputs)$half_sibs$pairs_dropped, c(0L, 0L, 0L))
})
