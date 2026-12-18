test_that("an rg heatmap shows only its own relationship", {
  rg <- data.table(level = "pooled", relationship = c("PO", "FS"), index_trait = "a",
                   relatives_trait = "b", rg = c(0.5, 0.9), l95_sandwich = 0.1, u95_sandwich = 1)
  plot <- plot_rg_heatmap(rg, "FS")
  expect_equal(plot$data$rg, 0.9)
  expect_equal(plot$labels$title, "Pooled rg, FS")
})

test_that("an estimate reads as value and interval, or NA", {
  expect_equal(format_estimate(c(0.5, NA), c(0.1, NA), c(0.9, NA)),
               c("0.500 (0.100, 0.900)", "NA"))
})

test_that("pooled sits below every stratum in a forest plot, whatever the labels", {
  d <- data.table(level = c("stratum", "stratum", "pooled"), region = c("south", "north", NA),
                  h2 = 0.5, l95_sandwich = 0.1, u95_sandwich = 0.9)
  expect_equal(levels(plot_forest(d, "h2", "region")$data$stratum),
               c("pooled", "south", "north"))
})

test_that("CIF panels run population, family history, cross", {
  cif <- data.table(cohort = c("cross", "population", "family_history"), index_trait = "a",
                    relatives_trait = c("b", NA, "a"), relationship = c("FS", NA, "FS"),
                    birth_year = "1950", age = 1, cif = 0.1)
  expect_equal(levels(plot_cif(cif, "birth_year")$data$panel),
               c("population: a", "family history: a, FS relatives with a",
                 "cross: a, FS relatives with b"))
})

test_that("the relatives ratio reads the last age both curves share, NA on a zero denominator", {
  curve <- function(cohort, relationship, birth_year, age, cif) {
    data.table(analysis_id = NA_character_, cohort = cohort, relationship = relationship,
               index_trait = "a", birth_year = birth_year, age = age, cif = cif)
  }
  cif <- rbind(
    # FS 1950: the curves share ages 0 and 10, not 30, 40 or 50.
    curve("with_relatives", "FS", "1950", c(0, 10, 30, 50), c(0, 0.1, 0.2, 0.3)),
    curve("without_relatives", "FS", "1950", c(0, 10, 40), c(0, 0.05, 0.1)),
    # FS 1975: they share only age 0, where the without-relatives CIF is 0.
    curve("with_relatives", "FS", "1975", c(0, 20), c(0, 0.2)),
    curve("without_relatives", "FS", "1975", c(0, 30), c(0, 0.1)),
    # PO 1950: no without-relatives curve, so no shared age.
    curve("with_relatives", "PO", "1950", c(0, 20), c(0, 0.2)),
    # Another trait's curve and the population curve are not read.
    curve("without_relatives", "FS", "1950", c(0, 10, 40), c(0, 0.5, 0.9))[, index_trait := "b"],
    curve("population", NA, "1950", c(0, 50), c(0, 0.25))
  )
  ratio <- relatives_cif_ratio(cif, "a", "birth_year")
  expect_equal(ratio$relationship, c("PO", "FS", "FS"))
  expect_equal(ratio$birth_year, c("1950", "1950", "1975"))
  expect_equal(ratio$age, c(NA, 10, 0))
  expect_equal(ratio$cif_with, c(NA, 0.1, 0))
  expect_equal(ratio$cif_without, c(NA, 0.05, 0))
  expect_equal(ratio$ratio, c(NA, 2, NA))
})

test_that("each relationship's panel shows the population curve, in RELATIONSHIPS order", {
  cif <- data.table(
    analysis_id = c("h2_a_FS", "h2_a_FS", "rg_a_b_FS", "rg_a_b_FS", rep(NA, 4)),
    cohort = c(rep("population", 4), "with_relatives", "without_relatives", "with_relatives",
               "without_relatives"),
    relationship = c(rep(NA, 4), "FS", "FS", "PO", "PO"), index_trait = "a",
    birth_year = "1950", age = c(0, 50, 0, 50, 0, 0, 0, 0), cif = 0
  )
  d <- plot_relatives_cif(cif, "a", "birth_year")$data
  expect_equal(levels(d$relationship), c("PO", "FS"))
  # The population curve, listed once per analysis, is drawn once in each panel.
  expect_equal(d[cohort == "population", .N, keyby = relationship]$N, c(2L, 2L))
  expect_equal(levels(d$cohort), c("population", "with_relatives", "without_relatives"))
})

test_that("every stratum's curves are drawn, past the 13 linetypes ggplot2 has", {
  strata <- as.character(seq(1900, by = 5, length.out = 16))
  curves <- function(cohort, relationship) {
    d <- CJ(birth_year = strata, age = c(0, 50))
    d[, `:=`(analysis_id = NA_character_, cohort = cohort, relationship = relationship,
             index_trait = "a", cif = age / 100)]
  }
  cif <- rbind(curves("population", NA_character_), curves("with_relatives", "FS"),
               curves("without_relatives", "FS"))
  drawn <- ggplot2::ggplot_build(plot_relatives_cif(cif, "a", "birth_year"))$data[[1]]
  expect_equal(length(unique(drawn$group)), 3L * length(strata))
  expect_false(anyNA(drawn$colour))
  expect_false(anyNA(drawn$linetype))
})
