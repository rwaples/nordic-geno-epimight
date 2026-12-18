test_that("summary counts from 1 to 5 are suppressed, 0 and 6 are kept", {
  summary <- data.table(trait = "t", relatives_kind = "FS", birth_year = c("1950", "1960"),
                        probands = c(100L, 100L), cases = c(6L, 3L), competing = c(0L, 40L),
                        censored = c(94L, 57L), with_relatives = c(5L, 60L),
                        with_affected_relatives = c(0L, 12L), relatives = c(120L, 70L),
                        affected_relatives = c(1L, 30L))
  out <- suppress_summary(summary, 5L)$table
  expect_equal(out$cases, c(6L, NA))
  expect_equal(out$with_relatives, c(NA, 60L))
  expect_equal(out$with_affected_relatives, c(0L, 12L))
  expect_equal(out$affected_relatives, c(NA, 30L))
  expect_equal(out$probands, c(100L, 100L))
})

test_that("hiding one outcome count hides the other two, so probands can't reveal it", {
  summary <- data.table(probands = 100L, cases = 3L, competing = 40L, censored = 57L,
                        with_relatives = 60L, with_affected_relatives = 12L, relatives = 70L,
                        affected_relatives = 30L)
  out <- suppress_summary(summary, 5L)
  expect_true(all(is.na(unlist(out$table[, .(cases, competing, censored)]))))
  expect_equal(out$hidden, 3L)
})

test_that("CIF rows with 1 to 5 cumulative cases are dropped, weighted counts included", {
  cif <- data.table(cohort = "family_history", index_trait = "t", relationship = "FS",
                    birth_year = "1950", age = 0:4, cif = c(0, 0.01, 0.02, 0.03, 0.05),
                    cases = c(0, 1, 4.5, 5, 6.2))
  out <- suppress_cif(cif, 5L, "birth_year")
  expect_equal(out$table$age, c(0L, 4L))
  expect_equal(out$hidden, 3L)
})

# A trait's population CIF and its FS CIFs with and without relatives, from the onset ages of
# the cases with and without a full sib: a row at age 0 and at each onset age, with the
# cases up to it. Ages are integers, as fread reads them from cif.tsv.
split_curves <- function(with, without) {
  curve <- function(cohort, relationship, onsets) {
    age <- c(0L, sort(unique(as.integer(onsets))))
    cases <- vapply(age, function(a) sum(onsets <= a), 0)
    data.table(cohort = cohort, index_trait = "t", relationship = relationship,
               birth_year = "1950", age = age, cif = cases / 100, cases = cases)
  }
  rbind(curve("population", NA, c(with, without)), curve("with_relatives", "FS", with),
        curve("without_relatives", "FS", without))
}
# The toy's trait1 FS 1950 start: by age 21, 7 cases, 6 with a full sib and 1 without.
WITH_FS <- c(5, 16, 17, 19, 20, 21, 22, 25)

test_that("a count hidden in one relatives CIF can't be read off the population and the other", {
  cif <- split_curves(WITH_FS, c(12, 25, 30, 30))
  # Row by row, the population's 7 and the with-relatives 6 at 21 would show the 1 without.
  expect_gt(derivable_small(cif[!small(cases, 5L)], "birth_year", 5L), 0L)
  out <- suppress_cif(cif, 5L, "birth_year")$table
  expect_equal(derivable_small(out, "birth_year", 5L), 0L)
  # The without-relatives curve ends with 4 cases, so neither relatives curve is shown.
  expect_equal(out[cohort != "population", .N], 0L)
  expect_equal(out[cohort == "population", age], c(0, 20, 21, 22, 25, 30))
})

test_that("what the export hides doesn't depend on the stratify column's name", {
  cif <- split_curves(WITH_FS, c(12, 25, 30, 30))
  kept <- suppress_cif(cif, 5L, "birth_year")$table
  # Names the rule's own code uses; data.table would read such a column in their place.
  for (name in c("min_count", "from", "keys", "curve", "pair")) {
    renamed <- setnames(copy(cif), "birth_year", name)[, (name) := "0"]
    out <- suppress_cif(renamed, 5L, name)$table
    expect_equal(out[, !name, with = FALSE], kept[, !"birth_year"], info = name)
  }
})

test_that("a relatives CIF with no case leaves the other shown like the population's", {
  cif <- split_curves(WITH_FS, numeric(0))
  out <- suppress_cif(cif, 5L, "birth_year")$table
  # Without a case, the with-relatives curve is the population curve; 0 is not hidden.
  expect_equal(out[cohort == "with_relatives", age], c(21, 22, 25))
  expect_equal(out[cohort == "population", age], c(0, 21, 22, 25))
  expect_equal(derivable_small(out, "birth_year", 5L), 0L)
})

test_that("relatives CIFs are shown from the first age both have more than 5 cases", {
  cif <- split_curves(c(WITH_FS, 35, 40), c(12, 25, 30, 30, 31, 33, 33, 33))
  out <- suppress_cif(cif, 5L, "birth_year")$table
  # The without-relatives curve reaches 8 at 33; the with-relatives curve passed 5 at 21.
  expect_equal(out[cohort == "without_relatives", age], 33)
  expect_equal(out[cohort == "with_relatives", age], c(35, 40))
  expect_equal(derivable_small(out, "birth_year", 5L), 0L)
})

test_that("the exported run record names files without their paths", {
  run <- list(inputs = list(site = list(path = "/secure/registry/dk.yaml", md5 = "abc")))
  out <- export_record(run, 5L, list(summary = 2L, cif = 1L))
  expect_equal(out$inputs$site, list(file = "dk.yaml", md5 = "abc"))
  expect_true(out$export$preliminary)
})
