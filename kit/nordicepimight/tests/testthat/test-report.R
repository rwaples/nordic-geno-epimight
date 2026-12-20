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

test_that("a relationship's plot has the population curve once and only that relationship's", {
  cif <- data.table(
    analysis_id = c("h2_a_FS", "h2_a_FS", "rg_a_b_FS", "rg_a_b_FS", rep(NA, 4)),
    cohort = c(rep("population", 4), "with_relatives", "without_relatives", "with_relatives",
               "without_relatives"),
    relationship = c(rep(NA, 4), "FS", "FS", "PO", "PO"), index_trait = "a",
    birth_year = "1950", age = c(0, 50, 0, 50, 0, 0, 0, 0), cif = 0
  )
  d <- plot_relatives_cif(cif, "a", "FS", "birth_year")$data
  # The population curve, listed once per analysis, is drawn once.
  expect_equal(d[, .N, keyby = cohort]$N, c(2L, 1L, 1L))
  expect_equal(unique(d$relationship), "FS")
  expect_equal(levels(d$cohort), c("population", "with_relatives", "without_relatives"))
})

test_that("each stratum gets a panel of its own, with all three curves", {
  strata <- as.character(seq(1900, by = 5, length.out = 16))
  curves <- function(cohort, relationship) {
    d <- CJ(birth_year = strata, age = c(0, 50))
    d[, `:=`(analysis_id = NA_character_, cohort = cohort, relationship = relationship,
             index_trait = "a", cif = age / 100)]
  }
  cif <- rbind(curves("population", NA_character_), curves("with_relatives", "FS"),
               curves("without_relatives", "FS"))
  built <- ggplot2::ggplot_build(plot_relatives_cif(cif, "a", "FS", "birth_year"))
  expect_equal(nrow(built$layout$layout), length(strata))
  drawn <- as.data.table(built$data[[1]])
  expect_equal(drawn[, uniqueN(group), by = PANEL]$V1, rep(3L, length(strata)))
  expect_false(anyNA(drawn$colour))
  expect_false(anyNA(drawn$linetype))
})

test_that("strata split into near-equal pages, sorted", {
  expect_equal(lengths(strata_pages(as.character(1:21), 16)), c(11L, 10L))
  expect_equal(lengths(strata_pages(as.character(1:110), 24)), rep(22L, 5))
  expect_equal(strata_pages(c("1950", "1900", "1925", "1900"), 24), list(c("1900", "1925", "1950")))
  expect_equal(strata_pages(character(), 24), list())
})

test_that("many strata take several plots, each within ggsave's 50 inches", {
  strata <- as.character(1900:2009)
  curves <- function(cohort, relationship) {
    d <- CJ(birth_year = strata, age = c(0, 50))
    d[, `:=`(analysis_id = NA_character_, cohort = cohort, relationship = relationship,
             index_trait = "a", cif = age / 100)]
  }
  cif <- rbind(curves("population", NA_character_), curves("with_relatives", "FS"),
               curves("without_relatives", "FS"))
  plots <- relatives_cif_plots(cif, "a", "FS", "birth_year")
  expect_length(plots, 5L)
  expect_true(all(vapply(plots, `[[`, 0, "height") < 50))
  panels <- vapply(plots, function(p) nrow(ggplot2::ggplot_build(p$plot)$layout$layout), 0L)
  expect_equal(panels, rep(22L, 5))
  expect_match(plots[[1]]$plot$labels$title, "1900 to 1921$")
  # Few strata: one plot, no range in its title.
  one <- relatives_cif_plots(cif[birth_year %chin% strata[1:6]], "a", "FS", "birth_year")
  expect_length(one, 1L)
  expect_match(one[[1]]$plot$labels$title, "by birth_year$")
})

test_that("a ratio grid holds 16 strata at most", {
  ends <- CJ(relationship = c("FS", "PO"), birth_year = as.character(1900:1920))[, ratio := 1]
  grids <- relatives_ratio_plots(ends, "a", "birth_year")
  expect_length(grids, 2L)
  columns <- vapply(grids, function(g) uniqueN(ggplot2::ggplot_build(g$plot)$plot$data$stratum), 0L)
  expect_equal(columns, c(11L, 10L))
})

test_that("the ratio grid has a row per relationship and a cell per stratum, '-' with no ratio", {
  ends <- data.table(relationship = rep(c("FS", "PO"), each = 2), birth_year = c("1900", "1950"),
                     ratio = c(1, 4, 0, NA))
  d <- ggplot2::ggplot_build(plot_relatives_ratio(ends, "a", "birth_year"))$plot$data
  # RELATIONSHIPS order from the top: PO above FS.
  expect_equal(levels(d$relationship), c("FS", "PO"))
  expect_equal(d$label, c("1.00", "4.00", "0.00", "-"))
  # Shades stop at 2 and 1/2; a ratio of 0 is the full 1/2 colour, a missing one grey.
  expect_equal(d$shade, c(0, 1, -1, NA))
})
