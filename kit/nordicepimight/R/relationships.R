# The eight relationships an analysis may name (ADR 0003, D13): the pedigreegraph pair
# codes each one sums, whether only the person's elders count (directional: the person is
# the pair's first member, the offspring, descendant or niece/nephew), and the relatedness
# EPIMIGHT uses, twice the nominal kinship. pedigreegraph gets no twin links, so twins
# come out as FS pairs, and relative_pairs leaves same-multiple-birth pairs out of FS.

RELATIONSHIPS <- data.table::data.table(
  relationship = c("PO", "FS", "HS", "mHS", "pHS", "Av", "1G", "1C"),
  pair_codes = list(c("MO", "FO"), "FS", c("MHS", "PHS"), "MHS", "PHS", "Av", "GP", "1C"),
  directional = c(TRUE, FALSE, FALSE, FALSE, FALSE, TRUE, TRUE, FALSE),
  relatedness = c(0.5, 0.5, 0.25, 0.25, 0.25, 0.25, 0.25, 0.125)
)
RELATIONSHIP_CHOICE <- sprintf("relationship must be one of %s",
                               paste(RELATIONSHIPS$relationship, collapse = ", "))
# The cohort step's relatives_n.tsv: relatives_n for every relationship, in this order.
RELATIVES_N_COLUMNS <- paste0("relatives_n_", RELATIONSHIPS$relationship)
# The half-sib pair codes. pedigreegraph calls two people MHS when they share a known
# mother but not both parents, so two children of one mother whose fathers are unknown are
# MHS though they may be full sibs; PHS likewise (ADR 0003, amendment of 2026-12-18).
HALF_SIB_CODES <- c("MHS", "PHS")

# The kinship degree the sandwich's max_degree must reach for each relationship.
relationship_degree <- function(relationship) {
  categories <- pedigreegraph::relationship_categories()
  degree <- stats::setNames(categories$degree, categories$code)
  codes <- RELATIONSHIPS$pair_codes[match(relationship, RELATIONSHIPS$relationship)]
  vapply(codes, function(c) if (is.null(c)) NA_real_ else max(degree[c]), numeric(1))
}

# Each person's relatives for the given relationships, from the validated pedigree, as
# pedigree rows: a list named by relationship of data.table(person, relative), whole
# numbers, which keep a register's pairs far smaller than its text ids would. A directional
# relationship lists only the person's elders (the pair's second member); the others list
# every pair both ways. Two members of one multiple-birth set are not FS unless their
# known sexes differ (SAP 4.1): a boy-girl pair is fraternal, a same-sex pair or one with
# an unknown sex may be MZ. Each pair in a set is judged by its own two sexes. Twins stay
# probands and every other kind of relative. Only full sibs share a set. With
# `half_sibs_need_both_parents`, an MHS or PHS pair counts only when both members have a
# known mother and a known father, a parent with a pedigree row (prepare_pedigree).
# Returns list(pairs, half_sibs): pairs the list above; half_sibs one row per half-sib
# relationship in `relationships`, with its pairs kept and dropped, each pair counted once.
relative_pairs <- function(pedigree, relationships, half_sibs_need_both_parents) {
  ids <- pedigree$id
  graph <- pedigreegraph::pedigree_graph(data.frame(
    id = seq_along(ids), mother = chmatch(pedigree$mother, ids),
    father = chmatch(pedigree$father, ids)
  ))
  wanted <- RELATIONSHIPS[relationship %in% relationships]
  pairs <- as.data.table(pedigreegraph::relationship_pairs(
    graph, categories = unique(unlist(wanted$pair_codes)), ids = FALSE, progress = FALSE
  ))
  # Each code's rows of `pairs`. The filters and each relationship's table below work on its
  # codes' rows only, so no temporary is as long as all the pairs.
  rows <- split(seq_len(nrow(pairs)), pairs$code)
  birth_set <- pedigree$multiple_birth_set
  if (is.null(birth_set)) {
    stop("the checked pedigree has no multiple_birth_set column; rerun the check step",
         call. = FALSE)
  }
  sex <- as.character(pedigree$sex)
  known <- sex %chin% c("1", "2")
  fs <- rows[["FS"]]
  if (length(fs) > 0) {
    first <- pairs$first[fs]
    second <- pairs$second[fs]
    twin <- fcoalesce(birth_set[first] == birth_set[second], FALSE) &
      !(known[first] & known[second] & sex[first] != sex[second])
    rows[["FS"]] <- fs[!twin]
  }
  parents_known <- !is.na(pedigree$mother) & !is.na(pedigree$father)
  dropped <- stats::setNames(integer(length(HALF_SIB_CODES)), HALF_SIB_CODES)
  if (half_sibs_need_both_parents) {
    for (code in intersect(HALF_SIB_CODES, names(rows))) {
      r <- rows[[code]]
      keep <- parents_known[pairs$first[r]] & parents_known[pairs$second[r]]
      rows[[code]] <- r[keep]
      dropped[[code]] <- sum(!keep)
    }
  }
  # pedigreegraph gives each pair once, under its closest code (relationship_pairs' help).
  pair_rows <- function(codes) sort(unlist(rows[codes], use.names = FALSE))
  half <- wanted[vapply(pair_codes, function(codes) all(codes %chin% HALF_SIB_CODES), NA)]
  half_sibs <- data.table(
    relationship = half$relationship,
    pairs_kept = vapply(half$pair_codes, function(codes) length(pair_rows(codes)), 0L),
    pairs_dropped = vapply(half$pair_codes, function(codes) sum(dropped[codes]), 0L)
  )
  out <- lapply(seq_len(nrow(wanted)), function(i) {
    r <- pair_rows(wanted$pair_codes[[i]])
    first <- pairs$first[r]
    second <- pairs$second[r]
    both <- if (wanted$directional[i]) {
      data.table(person = first, relative = second)
    } else {
      data.table(person = c(first, second), relative = c(second, first))
    }
    unique(both[person != relative])
  })
  list(pairs = stats::setNames(out, wanted$relationship), half_sibs = half_sibs)
}
