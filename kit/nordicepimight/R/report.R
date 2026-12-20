# Step 5, report: one self-contained HTML page from the step-4 tables (D17, D18). Each
# analysis gets its estimates, a forest plot, its CIF curves and its cohort counts; then
# each trait's CIFs with and without relatives against its population curve, the h2 forests
# per trait, the rg heatmaps per relationship and a summary table.

# Each row's stratify values joined by " / "; "pooled" for a pooled row.
stratum_label <- function(d, stratify) {
  label <- do.call(paste, c(lapply(stratify, function(s) as.character(d[[s]])), sep = " / "))
  if (is.null(d$level)) label else ifelse(d$level == "pooled", "pooled", label)
}

# Point and sandwich 95% interval per stratum and pooled, for the rows of one or more
# analyses; `colour` names the column that separates them (one line each).
plot_forest <- function(d, estimate, stratify, colour = NULL, title = NULL) {
  d <- copy(d)
  labels <- stratum_label(d, stratify)
  d[, stratum := factor(labels, levels = rev(c(sort(setdiff(unique(labels), "pooled")),
                                               "pooled")))]
  d <- d[, est := get(estimate)]
  aesthetics <- ggplot2::aes(x = est, y = stratum, xmin = l95_sandwich, xmax = u95_sandwich)
  if (!is.null(colour)) aesthetics$colour <- as.name(colour)
  dodge <- ggplot2::position_dodge(width = 0.5)
  ggplot2::ggplot(d[is.finite(est)], aesthetics) +
    ggplot2::geom_vline(xintercept = 0, colour = "grey70") +
    ggplot2::geom_pointrange(position = dodge, size = 0.3) +
    ggplot2::labs(x = sprintf("%s (sandwich 95%% CI)", estimate), y = NULL, title = title) +
    ggplot2::theme_minimal(base_size = 11)
}

# Pooled rg per index trait (rows) and relatives' trait (columns) for one relationship.
plot_rg_heatmap <- function(rg, rel) {
  d <- rg[level == "pooled" & relationship == rel]
  d[, label := ifelse(is.finite(rg), sprintf("%.2f\n(%.2f, %.2f)", rg, l95_sandwich, u95_sandwich),
                      "NA")]
  ggplot2::ggplot(d, ggplot2::aes(x = relatives_trait, y = index_trait, fill = rg)) +
    ggplot2::geom_tile(colour = "white") +
    ggplot2::geom_text(ggplot2::aes(label = label), size = 3) +
    ggplot2::scale_fill_gradient2(limits = c(-1, 1), oob = scales::squish, na.value = "grey90") +
    ggplot2::labs(x = "relatives' trait", y = "index trait",
                  title = sprintf("Pooled rg, %s", rel)) +
    ggplot2::theme_minimal(base_size = 11)
}

# CIF curves of one analysis, one panel per cohort, one line per stratum. `legend` titles
# the strata: the plan's names of the stratify columns when they are stratum_columns'.
plot_cif <- function(cif, stratify, legend = paste(stratify, collapse = " / ")) {
  d <- copy(cif)
  d[, stratum := stratum_label(d, stratify)]
  d[, panel := ifelse(cohort == "population", sprintf("population: %s", index_trait),
                      sprintf("%s: %s, %s relatives with %s", sub("_", " ", cohort), index_trait,
                              relationship, relatives_trait))]
  order <- unique(d[order(match(cohort, c("population", "family_history", "cross")), index_trait),
                    panel])
  d[, panel := factor(panel, levels = order)]
  ggplot2::ggplot(d, ggplot2::aes(x = age, y = cif, colour = stratum)) +
    ggplot2::geom_step() +
    ggplot2::facet_wrap(~panel, ncol = 3) +
    ggplot2::labs(x = "age", y = "cumulative incidence", colour = legend) +
    ggplot2::theme_minimal(base_size = 10)
}

# The three curves of plot_relatives_cif: name, colour (Okabe-Ito) and linetype.
RELATIVES_CURVES <- data.table(
  cohort = c("population", unname(RELATIVES_COHORTS)),
  label = c("population", "with relatives", "without relatives"),
  colour = c("grey40", "#0072B2", "#D55E00"),
  linetype = c("solid", "11", "44")
)
RELATIVES_PANEL_COLUMNS <- 4L
# The most strata in one plot_relatives_cif (six rows of panels, about 12 inches) and in
# one plot_relatives_ratio (the columns whose ratios still fit side by side); more strata
# take more plots.
RELATIVES_PANELS_PER_PLOT <- 24L
RELATIVES_GRID_COLUMNS <- 16L

# One column of RELATIVES_CURVES, named by cohort.
relatives_curves <- function(column) {
  stats::setNames(RELATIVES_CURVES[[column]], RELATIVES_CURVES$cohort)
}

# One trait's population CIF against its CIFs with and without relatives of one
# relationship (`rel`): one panel per stratum, so that each holds three curves however
# many strata there are, each with its own y axis, so that a jump at the end of one
# stratum's follow-up doesn't flatten the others. `legend` names the stratify columns;
# `shown`, when given, the strata to draw (stratum_label), named in the title.
plot_relatives_cif <- function(cif, trait, rel, stratify,
                               legend = paste(stratify, collapse = " / "), shown = NULL) {
  d <- relatives_curves_of(cif, trait, rel, stratify)
  if (!is.null(shown)) d <- d[stratum %chin% shown]
  d[, cohort := factor(cohort, levels = RELATIVES_CURVES$cohort)]
  ggplot2::ggplot(d, ggplot2::aes(x = age, y = cif, colour = cohort, linetype = cohort)) +
    ggplot2::geom_step() +
    ggplot2::facet_wrap(~stratum, ncol = RELATIVES_PANEL_COLUMNS, scales = "free_y") +
    ggplot2::scale_colour_manual(values = relatives_curves("colour"),
                                 labels = relatives_curves("label"), drop = FALSE) +
    ggplot2::scale_linetype_manual(values = relatives_curves("linetype"),
                                   labels = relatives_curves("label"), drop = FALSE) +
    ggplot2::labs(x = "age", y = "cumulative incidence", colour = NULL, linetype = NULL,
                  title = sprintf("%s, %s: CIF with and without relatives, by %s%s", trait, rel,
                                  legend, strata_range(shown))) +
    ggplot2::theme_minimal(base_size = 10) +
    ggplot2::theme(legend.position = "bottom",
                   panel.border = ggplot2::element_rect(fill = NA, colour = "grey85"))
}

# The rows plot_relatives_cif draws for one trait and relationship: the trait's population
# curve, listed once per analysis, once, and the relationship's curves, with their stratum.
relatives_curves_of <- function(cif, trait, rel, stratify) {
  population <- unique(cif[cohort == "population" & index_trait == trait, !"analysis_id"])
  relatives <- cif[cohort %chin% RELATIVES_COHORTS & index_trait == trait & relationship == rel]
  d <- rbind(copy(population)[, relationship := rel], relatives[, !"analysis_id"])
  d[, stratum := stratum_label(d, stratify)]
}

# Stratum labels, sorted, in as few pages of at most `size` as there can be, of near equal
# length: 21 in pages of 16 make pages of 11 and 10.
strata_pages <- function(labels, size) {
  labels <- sort(unique(labels))
  if (length(labels) == 0) {
    return(list())
  }
  per_page <- ceiling(length(labels) / ceiling(length(labels) / size))
  unname(split(labels, ceiling(seq_along(labels) / per_page)))
}

# ", <first> to <last>" for a title, when only `shown` strata are drawn.
strata_range <- function(shown) {
  if (is.null(shown)) "" else sprintf(", %s to %s", shown[1], shown[length(shown)])
}

# The plots of one trait's curves for one relationship, RELATIVES_PANELS_PER_PLOT strata
# at most in each, as list(plot, height in inches) per plot.
relatives_cif_plots <- function(cif, trait, rel, stratify,
                                legend = paste(stratify, collapse = " / ")) {
  pages <- strata_pages(relatives_curves_of(cif, trait, rel, stratify)$stratum,
                        RELATIVES_PANELS_PER_PLOT)
  lapply(pages, function(page) {
    shown <- if (length(pages) > 1) page else NULL
    list(plot = plot_relatives_cif(cif, trait, rel, stratify, legend, shown),
         height = 1.3 + 1.8 * ceiling(length(page) / RELATIVES_PANEL_COLUMNS))
  })
}

# The grids of one trait's ratios (relatives_cif_ratio's `ends`), RELATIVES_GRID_COLUMNS
# strata at most in each, as list(plot, height in inches) per grid.
relatives_ratio_plots <- function(ends, trait, stratify,
                                  legend = paste(stratify, collapse = " / ")) {
  pages <- strata_pages(stratum_label(ends, stratify), RELATIVES_GRID_COLUMNS)
  lapply(pages, function(page) {
    shown <- if (length(pages) > 1) page else NULL
    list(plot = plot_relatives_ratio(ends, trait, stratify, legend, shown),
         height = 1.4 + 0.35 * uniqueN(ends$relationship))
  })
}

# relatives_cif_ratio's ratios of one trait as a grid: a row per relationship, in
# RELATIONSHIPS order, and a column per stratum (only the `shown` ones, when given). Blue
# where the CIF with relatives is the higher, orange where it is the lower, full colour at
# 2 or 1/2; grey and "-" where there is no ratio.
plot_relatives_ratio <- function(ends, trait, stratify,
                                 legend = paste(stratify, collapse = " / "), shown = NULL) {
  d <- copy(ends)
  rows <- rev(intersect(RELATIONSHIPS$relationship, d$relationship))
  d[, `:=`(stratum = stratum_label(d, stratify),
           relationship = factor(relationship, levels = rows),
           shade = pmax(pmin(log2(ratio), 1), -1),
           label = ifelse(is.na(ratio), "-", sprintf("%.2f", ratio)))]
  if (!is.null(shown)) d <- d[stratum %chin% shown]
  many <- uniqueN(d$stratum) > 8L
  colours <- relatives_curves("colour")
  ggplot2::ggplot(d, ggplot2::aes(x = stratum, y = relationship, fill = shade)) +
    ggplot2::geom_tile(colour = "white") +
    ggplot2::geom_text(ggplot2::aes(label = label), size = 3) +
    ggplot2::scale_fill_gradient2(low = colours[[RELATIVES_COHORTS[["without"]]]], mid = "white",
                                  high = colours[[RELATIVES_COHORTS[["with"]]]], limits = c(-1, 1),
                                  breaks = c(-1, 0, 1), labels = c("1/2", "1", "2"),
                                  na.value = "grey90", name = "with / without") +
    ggplot2::labs(x = legend, y = NULL,
                  title = paste0(trait, ": CIF with over without relatives, at the last age ",
                                 "both share", strata_range(shown))) +
    ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(panel.grid = ggplot2::element_blank(),
                   axis.text.x = ggplot2::element_text(angle = if (many) 90 else 0, vjust = 0.5))
}

# Per relationship (RELATIONSHIPS order) and stratum of one trait's CIFs with and without
# relatives, both CIFs at the last age both curves have a row (as h2_table_end reads "share")
# and their ratio, NA where the without-relatives CIF is 0 there. A stratum where the curves
# share no age has NA age and values.
relatives_cif_ratio <- function(cif, trait, stratify) {
  keys <- c("relationship", stratify)
  curve <- function(which, name) {
    d <- cif[index_trait == trait & cohort == which, c(keys, "age", "cif"), with = FALSE]
    setnames(d, "cif", name)
  }
  shared <- merge(curve(RELATIVES_COHORTS[["with"]], "cif_with"),
                  curve(RELATIVES_COHORTS[["without"]], "cif_without"), by = c(keys, "age"))
  last <- shared[order(age), .SD[.N], by = keys]
  cells <- unique(cif[index_trait == trait & cohort %chin% RELATIVES_COHORTS, ..keys])
  d <- merge(cells, last, by = keys, all.x = TRUE)
  d[, ratio := ifelse(cif_without > 0, cif_with / cif_without, NA_real_)]
  d[order(match(relationship, RELATIONSHIPS$relationship))]
}

# Estimate (sandwich 95% CI) as text; NA when there is none.
format_estimate <- function(est, lo, hi) {
  ifelse(is.finite(est), sprintf("%.3f (%.3f, %.3f)", est, lo, hi), "NA")
}

# Renders report.html into `out` from the tables and run.yaml there; `dir` is scratch space.
render_report <- function(out, dir) {
  # knitr changes into `dir`, so relative paths would no longer resolve.
  out <- normalizePath(out, mustWork = TRUE)
  dir <- normalizePath(dir, mustWork = TRUE)
  rmarkdown::render(
    system.file("report.Rmd", package = "nordicepimight", mustWork = TRUE),
    params = list(out = out), output_file = "report.html",
    output_dir = out, intermediates_dir = dir, knit_root_dir = dir,
    envir = new.env(), quiet = TRUE
  )
}

run_report <- function(study_path, out, dir) {
  path <- render_report(out, dir)
  cat(sprintf("report: %s\n", path))
  TRUE
}
