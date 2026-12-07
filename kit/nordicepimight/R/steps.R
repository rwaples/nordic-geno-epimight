# The kit's steps run in order, each from `pixi run <step> SITE.yaml OUT/`, and write
# OUT/<n>_<step>/. A step starts only when the one before it has finished (its DONE
# marker), and starting a step deletes its own output and every later step's, so OUT/
# never mixes runs.

STEPS <- c("check", "cohort", "epimight", "tables", "report", "export")
STEP_DIRS <- stats::setNames(paste0(seq_along(STEPS), "_", STEPS), STEPS)
# Files later steps write at the top of OUT/, by the step that writes them.
TOP_LEVEL_OUTPUTS <- list(
  tables = c("h2.tsv", "rg.tsv", "cif.tsv", "cohort_summary.tsv", "run.yaml"),
  report = "report.html"
)

step_dir <- function(out, step) file.path(out, STEP_DIRS[[step]])

# Both images write /opt/kit/IMAGE_VERSION, which marks the kit as running in an image.
# Each also sets KIT_COMMAND to what its users type before a command, which messages name:
# `apptainer run IMAGE` in the Apptainer image (container/nordicepimight.def) and
# `nordicepimight` in the Docker image (container/docker/Dockerfile). From a checkout it is
# `pixi run`.
IMAGE_MARKER <- "/opt/kit/IMAGE_VERSION"
in_image <- function() file.exists(IMAGE_MARKER)
kit_command <- function(command = Sys.getenv("KIT_COMMAND"), image = in_image()) {
  if (nzchar(command)) command else if (image) "nordicepimight" else "pixi run"
}

# The runtime the image runs in, which decides what the user can see from it. Apptainer
# and Singularity set these variables in every container, including one pulled from the
# Docker image; Docker writes /.dockerenv. Any other runtime (Podman, enroot, ...) is
# "other": the kit names the folders but assumes nothing about its mounts or disk.
container_runtime <- function(vars = Sys.getenv(c("APPTAINER_CONTAINER",
                                                  "SINGULARITY_CONTAINER")),
                              docker_marker = "/.dockerenv") {
  if (any(nzchar(vars))) "apptainer" else if (file.exists(docker_marker)) "docker" else "other"
}

# `path` as a full path, whether or not it exists: from `from` when relative, with `.`,
# `..` and repeated slashes removed. Only the images use it, so it reads Linux paths.
full_path <- function(path, from = getwd()) {
  path <- path.expand(path)
  if (!startsWith(path, "/")) path <- file.path(from, path)
  kept <- character()
  for (part in strsplit(path, "/+")[[1]]) {
    if (part == "..") {
      kept <- utils::head(kept, -1)
    } else if (!(part %in% c("", "."))) {
      kept <- c(kept, part)
    }
  }
  paste0("/", paste(kept, collapse = "/"))
}

# The folders a run names, which the image must see: the site file's folder, its
# data_folder, the folders of its pedigree and plan, and OUT/'s parent (OUT/ itself when
# that is the root). They are read from the site file as written, so they are known even
# when the image can't see them. A site file that is a link is read from its target's
# folder, as read_study reads it, and the link's folder is kept too. A folder inside
# another one is dropped, and so is the image's own /opt/kit.
run_folders <- function(study_path, out = NULL) {
  linked <- dirname(full_path(study_path))
  site <- if (file.exists(study_path)) dirname(normalizePath(study_path)) else linked
  raw <- if (file.exists(study_path)) {
    tryCatch(yaml::read_yaml(study_path), error = function(e) NULL)
  }
  named <- function(key, parent = FALSE) {
    value <- if (is.list(raw)) raw[[key]]
    if (!is.character(value) || length(value) != 1) {
      return(NULL)
    }
    path <- full_path(resolve_path(site, value))
    if (parent) dirname(path) else path
  }
  out_parent <- if (!is.null(out)) {
    parent <- dirname(full_path(out))
    if (parent == "/") full_path(out) else parent
  }
  outermost(c(site, linked, named("data_folder"), named("pedigree_path", parent = TRUE),
              named("plan", parent = TRUE), out_parent))
}

# `folders` without those inside another of them, the root, and the image's own /opt/kit.
outermost <- function(folders) {
  folders <- unique(folders)
  within <- function(a, b) a == b || startsWith(a, paste0(b, "/"))
  nested <- vapply(folders, function(f) any(vapply(setdiff(folders, f), within, NA, a = f)), NA)
  folders[!nested & folders != "/" & !vapply(folders, within, NA, b = "/opt/kit")]
}

# Inside an image a file that exists on the server can look missing. Apptainer shows the
# home folder, the current folder, /tmp and the folders bound; Docker shows only the
# folders mounted with -v. The hint is the line to paste: `folders` (run_folders) as
# Apptainer's bind variable, which serves every later command of the shell or job script,
# or as Docker's -v flags. With no folders it names a placeholder; NULL when Docker
# already shows every one of them. Under Docker a folder
# already on a mount needs no flag, and one that exists off every mount is the container's
# own, such as the working folder /data when no -w was given: the server has no such
# folder, so the hint says to mount the folder the user runs from.
bind_hint <- function(folders = NULL, runtime = container_runtime(), command = kit_command(),
                      mounts = mount_points()) {
  own <- FALSE
  if (runtime == "docker" && !is.null(mounts) && length(folders) > 0) {
    mounted <- vapply(folders, on_mount, NA, mounts = mounts)
    own <- any(!mounted & dir.exists(folders))
    folders <- folders[!mounted & !dir.exists(folders)]
    # Every folder is on a mount: what is missing is missing on the server too.
    if (length(folders) == 0 && !own) {
      return(NULL)
    }
  }
  known <- length(folders) > 0 || own
  if (!known) folders <- "/path/to/folder"
  what <- if (known) "the folders this run names" else "the folder the file or folder is in"
  link <- "If a file in one of them is a link, add the folder the link points to."
  quoted <- function(x) ifelse(grepl("^[A-Za-z0-9_./,:-]+$", x), x, shQuote(x))
  if (runtime == "other") {
    return(paste0(
      "The container may not see ", what, ". Make each visible at its own path:\n  ",
      paste(folders, collapse = "\n  "), "\n", link
    ))
  }
  if (runtime == "apptainer") {
    return(paste0(
      "The image sees only your home folder, the current folder, /tmp and the folders you ",
      "bind. Bind ", what, ", once for the shell or job script; each must exist:\n",
      "  export APPTAINER_BIND=", quoted(paste(folders, collapse = ",")), "\n",
      "With Singularity the variable is SINGULARITY_BIND. ", link
    ))
  }
  paste0(
    "The container sees only the folders you mount with -v. Mount ", what,
    ", each at its own path:\n",
    "  docker run ",
    paste(c(if (own) "-v \"$PWD\":\"$PWD\" -w \"$PWD\"",
            if (length(folders) > 0) sprintf("-v %s", quoted(paste0(folders, ":", folders)))),
          collapse = " "),
    " IMAGE ", command, " ...\n",
    if (own) "The first mounts the folder you run from and works in it. ", link
  )
}

# What the kit sees of a path it can't find: the deepest folder that exists and the first
# part that doesn't, or the link that part is when its target is out of sight. NULL when
# the path exists. For a link, the attribute `folder` is the folder its target is in,
# which the image must see too.
explain_missing <- function(path) {
  seen <- "/"
  for (part in strsplit(full_path(path), "/")[[1]][-1]) {
    here <- file.path(sub("/$", "", seen), part)
    if (!file.exists(here)) {
      target <- Sys.readlink(here)
      if (!is.na(target) && nzchar(target)) {
        target <- full_path(target, dirname(here))
        return(structure(sprintf("%s is a link to %s, which is not found", here, target),
                         folder = dirname(target)))
      }
      return(sprintf("%s is found, but not %s in it", seen, part))
    }
    seen <- here
  }
  NULL
}

# The container's mount points, the fifth field of each line of /proc/self/mountinfo, with
# its octal escapes (\040 space, \011 tab, \012 newline, \134 backslash) decoded; NULL
# where there is no such file.
mount_points <- function(file = "/proc/self/mountinfo") {
  if (!file.exists(file)) {
    return(NULL)
  }
  vapply(vapply(strsplit(readLines(file), " "), `[`, "", 5), unescape_octal, "", USE.NAMES = FALSE)
}

unescape_octal <- function(x) {
  codes <- regmatches(x, gregexpr("\\\\[0-7]{3}", x))[[1]]
  for (code in unique(codes)) {
    x <- gsub(code, intToUtf8(strtoi(substring(code, 2), 8L)), x, fixed = TRUE)
  }
  x
}

# Whether `path` is in a folder mounted into the container, not on the container's own disk.
on_mount <- function(path, mounts) {
  path <- full_path(path)
  mounts <- setdiff(mounts, "/")
  any(path == mounts | startsWith(path, paste0(mounts, "/")))
}

# Creates an output folder. Under Docker, an output folder on the container's own disk
# would be deleted with the container, so the run stops. In either image, a folder that
# can't be created is most often under a folder the image can't see or can't write to;
# `folders` (run_folders) are those the hint then names.
create_out_dir <- function(dir, folders = NULL, image = in_image(),
                           runtime = container_runtime(), mounts = mount_points()) {
  if (image && runtime == "docker" && !is.null(mounts) && !on_mount(dir, mounts)) {
    stop(paste(
      sprintf("the output folder %s is on the container's own disk, which is deleted when",
              full_path(dir)),
      "the container exits. Mount the folder you run from at its own path and work in it:",
      "docker run -v \"$PWD\":\"$PWD\" -w \"$PWD\" ..., or give OUT/ as a full path in a",
      "folder you mount."
    ), call. = FALSE)
  }
  if (!dir.exists(dir) && !dir.create(dir, recursive = TRUE, showWarnings = FALSE)) {
    stop(paste(sprintf("can't create the output folder %s.", dir),
               if (image) bind_hint(folders, runtime) else "Check that you may write there."),
         call. = FALSE)
  }
  dir
}

begin_step <- function(out, step, folders = NULL) {
  i <- match(step, STEPS)
  if (i > 1 && !file.exists(file.path(step_dir(out, STEPS[i - 1]), "DONE"))) {
    stop(sprintf("%s has not finished in %s; run `%s %s` first", STEPS[i - 1], out,
                 kit_command(), STEPS[i - 1]), call. = FALSE)
  }
  for (later in STEPS[i:length(STEPS)]) {
    unlink(step_dir(out, later), recursive = TRUE)
    unlink(file.path(out, TOP_LEVEL_OUTPUTS[[later]]))
  }
  create_out_dir(step_dir(out, step), folders)
}

finish_step <- function(out, step) {
  writeLines(format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"), file.path(step_dir(out, step), "DONE"))
}

# Each step's function, looked up when a step runs.
step_functions <- function() {
  list(check = run_check, cohort = run_cohort, epimight = run_epimight, tables = run_tables,
       report = run_report, export = run_export)
}

# The commands a user can type. The images' nordicepimight command adds template, pedsum
# and help.
kit_commands <- function(image = in_image()) {
  c("study", STEPS, "selftest", if (image) c("template", "pedsum", "help"))
}

# local/example.yaml as a site file for the image: its checkout-only header comments
# dropped and its plan path pointing into the image, keeping the comment column.
site_template <- function(example) {
  lines <- readLines(example)
  body <- lines[cumsum(!startsWith(lines, "#")) > 0]
  m <- regmatches(body, regexec("^plan: \\.\\./plan/(\\S+)( *)(.*)$", body))
  i <- which(lengths(m) > 0)
  if (length(i) != 1) stop(sprintf("%s has no `plan: ../plan/...` line", example), call. = FALSE)
  plan <- m[[i]]
  # /opt/kit/plan/ is 6 characters longer than ../plan/; at least one space before a comment.
  pad <- if (plan[4] == "") "" else strrep(" ", max(1, nchar(plan[3]) - 6))
  body[i] <- paste0("plan: /opt/kit/plan/", plan[2], pad, plan[4])
  c("# Site file for the nordic-geno-epimight image. The image must see every folder below:",
    "# with Apptainer, list those outside your home folder in APPTAINER_BIND (or --bind);",
    "# with Docker, mount each with -v at the same path.", body)
}

# `pixi run <command> ...`: a step, every step in order (study), or the self-test.
main <- function(command, args = commandArgs(trailingOnly = TRUE)) {
  if (command == "selftest") {
    if (length(args) != 1) stop(sprintf("usage: %s selftest OUT/", kit_command()), call. = FALSE)
    quit(status = if (run_selftest(args[1])) 0 else 1, save = "no")
  }
  if (command == "study") {
    return(invisible(run_study(args)))
  }
  if (command == "template") {
    return(invisible(cat(site_template("local/example.yaml"), sep = "\n")))
  }
  if (!(command %in% STEPS)) {
    stop(sprintf("unknown command %s; the commands are %s", command,
                 paste(kit_commands(), collapse = ", ")), call. = FALSE)
  }
  run_step(command, step_functions()[[command]], args)
}

# pixi run study SITE.yaml OUT/: every step in order, stopping at the first that fails. Each
# step runs in its own R process, as `pixi run <step>` does: pedigreegraph fixes its thread
# pool for the life of a process, and the epimight step gives each of its runs a share.
run_study <- function(args = commandArgs(trailingOnly = TRUE)) {
  if (length(args) != 2) {
    stop(sprintf("usage: %s study SITE.yaml OUT/", kit_command()), call. = FALSE)
  }
  for (step in STEPS) {
    cat(sprintf("== %s\n", step))
    status <- system2(file.path(R.home("bin"), "Rscript"),
                      c("-e", shQuote(sprintf("nordicepimight::main(\"%s\")", step)),
                        shQuote(args)))
    if (status != 0) quit(status = 1, save = "no")
  }
  invisible(TRUE)
}

# Stops when this kit is not the one the check step ran with, so the kit run.yaml names
# made every step of the run.
stop_if_kit_changed <- function(out, now = kit_source()) {
  was <- yaml::read_yaml(file.path(step_dir(out, "check"), "run.yaml"))$kit
  label <- function(kit) {
    sprintf("%s, commit %s", kit$version %||% "not recorded", kit$commit %||% "not recorded")
  }
  if (label(was) != label(now)) {
    stop(sprintf("`%s check` ran in %s with another kit (%s); this one is %s. Rerun it",
                 kit_command(), out, label(was), label(now)), call. = FALSE)
  }
}

# The site's `threads`, for every pool a step can start: data.table's OpenMP threads,
# pedigreegraph's rayon pool, and the forks of EPIMIGHT's mclapply, whose default is 2
# (Windows' mclapply ignores the option and runs serially). The epimight step splits them
# among its runs (epimight_split; data.table stays on one thread in a fork). OpenBLAS reads
# OPENBLAS_NUM_THREADS at startup, so pixi.toml and the image's command set it. read_study
# gives the defaults for an invalid value (check reports it) and no study for a site file it
# can't read.
use_threads <- function(study_path, step = NULL) {
  study <- tryCatch(read_study(study_path)$study, error = function(e) NULL)
  n <- if (identical(step, "epimight")) epimight_split(study)$threads else study$threads %||% 1L
  data.table::setDTthreads(n)
  pedigreegraph::configure_threads(n)
  options(mc.cores = n)
  invisible(n)
}

# One step: reads `SITE.yaml OUT/` from the command line, sets the site's threads, runs
# `fun(study_path, out, dir)` in a fresh step directory, and marks it done when `fun`
# returns TRUE. Exits 1 otherwise.
run_step <- function(step, fun, args = commandArgs(trailingOnly = TRUE)) {
  if (length(args) != 2) {
    stop(sprintf("usage: %s %s SITE.yaml OUT/", kit_command(), step), call. = FALSE)
  }
  study_path <- args[1]
  out <- sub("/+$", "", args[2])
  if (!file.exists(study_path)) {
    stop(paste(sprintf("%s not found.", study_path),
               if (in_image()) bind_hint(run_folders(study_path, out))), call. = FALSE)
  }
  if (step != "check" && file.exists(file.path(step_dir(out, "check"), "DONE"))) {
    inputs <- changed_inputs(study_path, out)
    # Changed inputs first: a site file or plan that names other files leaves the old ones
    # unread, not missing.
    if (length(inputs$changed) > 0) {
      stop(sprintf("these inputs differ from what `%s check` saw in %s; rerun `%s check`:\n  %s",
                   kit_command(), out, kit_command(),
                   paste(inputs$changed, collapse = "\n  ")), call. = FALSE)
    }
    if (length(inputs$gone) > 0) {
      stop(sprintf("these inputs `%s check` read in %s are not found now:\n  %s",
                   kit_command(), out,
                   paste(sprintf("%s (check read %s)", names(inputs$gone), inputs$gone),
                         collapse = "\n  ")),
           if (in_image()) paste0("\n", bind_hint(run_folders(study_path, out))),
           call. = FALSE)
    }
    stop_if_kit_changed(out)
  }
  use_threads(study_path, step)
  dir <- begin_step(out, step, if (in_image()) run_folders(study_path, out))
  ok <- fun(study_path, out, dir)
  if (isTRUE(ok)) {
    finish_step(out, step)
  } else {
    quit(status = 1, save = "no")
  }
  invisible(ok)
}
