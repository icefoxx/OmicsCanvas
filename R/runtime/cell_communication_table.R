# Shared table handling for the cell-communication plugins (cell_communication_network,
# cell_communication_heatmap, signaling_role_plot). Each plugin keeps its own copy so the
# plugins stay independent; keep the copies identical when changing one.
#
# Sourced by plot.R after it defines: chr(), chr_vec(), num(), flag(), param(), find_column(),
# fail(), log_msg(), read_table().
#
# Input: one row per sender, receiver and ligand-receptor pair (the long communication table
# of a ligand-receptor inference tool), or an already aggregated sender-receiver table.
#   count    = number of ligand-receptor pairs with p <= pvalue_threshold for sender -> receiver
#   strength = sum of their communication probabilities

CC_DEFAULTS <- list(
  source = c('source', 'sender', 'source_group', 'from'),
  target = c('target', 'receiver', 'target_group', 'to'),
  pathway = c('pathway_name', 'pathway', 'signaling'),
  ligand = c('ligand'),
  receptor = c('receptor'),
  interaction = c('interaction_name_2', 'interaction_name', 'interaction', 'lr_pair'),
  value = c('prob', 'probability', 'weight', 'strength', 'score', 'value', 'count'),
  pvalue = c('pval', 'pvalue', 'p_value', 'p.value', 'p_val'),
  condition = c('condition', 'datasets', 'dataset', 'sample_group')
)

cc_parse_mode <- function(df, allowed) {
  mode <- chr('input_mode', 'auto')
  if (!mode %in% c('auto', allowed)) mode <- 'auto'
  if (mode != 'auto') return(mode)
  lower <- tolower(colnames(df))
  if ('roles' %in% allowed && all(c('outgoing', 'incoming') %in% lower)) return('roles')
  has_lr <- any(c(CC_DEFAULTS$ligand, CC_DEFAULTS$interaction, CC_DEFAULTS$pvalue) %in% lower) ||
    nzchar(chr('pvalue_column', ''))
  if (has_lr || !'aggregated' %in% allowed) return('interactions')
  'aggregated'
}

cc_as_num <- function(x) suppressWarnings(as.numeric(as.character(x)))

# Read the main table into a standard frame:
#   source, target, pathway, lr, prob, pval, condition
cc_read_interactions <- function(df, allowed = c('interactions', 'aggregated'), need_lr = FALSE) {
  mode <- cc_parse_mode(df, allowed)
  src <- find_column(df, 'source_column', CC_DEFAULTS$source)
  tgt <- find_column(df, 'target_column', CC_DEFAULTS$target)
  val <- find_column(df, 'value_column', CC_DEFAULTS$value)
  pw <- find_column(df, 'pathway_column', CC_DEFAULTS$pathway, required = FALSE)
  cond <- find_column(df, 'condition_column', CC_DEFAULTS$condition, required = FALSE)
  pv <- NULL
  lr_col <- NULL
  lig <- NULL
  rec <- NULL
  if (mode == 'interactions') {
    pv <- find_column(df, 'pvalue_column', CC_DEFAULTS$pvalue, required = FALSE)
  }
  if (mode == 'interactions' && need_lr) {
    lr_col <- find_column(df, 'interaction_column', CC_DEFAULTS$interaction, required = FALSE)
    lig <- find_column(df, 'ligand_column', CC_DEFAULTS$ligand, required = FALSE)
    rec <- find_column(df, 'receptor_column', CC_DEFAULTS$receptor, required = FALSE)
  }
  d <- data.frame(
    source = trimws(as.character(df[[src]])),
    target = trimws(as.character(df[[tgt]])),
    pathway = if (is.null(pw)) 'All' else trimws(as.character(df[[pw]])),
    prob = cc_as_num(df[[val]]),
    pval = if (is.null(pv)) NA_real_ else cc_as_num(df[[pv]]),
    condition = if (is.null(cond)) 'all' else trimws(as.character(df[[cond]])),
    stringsAsFactors = FALSE
  )
  d$lr <- if (!is.null(lr_col)) {
    as.character(df[[lr_col]])
  } else if (!is.null(lig) && !is.null(rec)) {
    paste(df[[lig]], df[[rec]], sep = ' - ')
  } else {
    NA_character_
  }
  n0 <- nrow(d)
  bad <- is.na(d$source) | is.na(d$target) | !nzchar(d$source) | !nzchar(d$target) | !is.finite(d$prob)
  if (any(bad)) log_msg(sprintf('Dropped %d rows with an empty group or a non-numeric %s', sum(bad), val))
  d <- d[!bad, , drop = FALSE]
  neg <- d$prob < 0
  if (any(neg)) {
    log_msg(sprintf('Dropped %d rows with a negative %s (communication values are non-negative)', sum(neg), val))
    d <- d[!neg, , drop = FALSE]
  }
  if (!nrow(d)) fail('No usable rows in the input', sprintf('%d rows read, none with groups and a numeric %s', n0, val),
                     'Check source_column, target_column and value_column.')

  thr <- num('pvalue_threshold', 0.05)
  n_nonsig <- 0
  if (mode == 'interactions') {
    if (is.null(pv)) {
      log_msg('No p-value column found: every row is treated as significant')
    } else {
      keep <- is.na(d$pval) | d$pval <= thr
      n_nonsig <- sum(!keep)
      if (n_nonsig) log_msg(sprintf('Dropped %d interactions with p > %g (pvalue_threshold)', n_nonsig, thr))
      d <- d[keep, , drop = FALSE]
    }
    d <- d[d$prob > 0, , drop = FALSE]
  }

  # Pathway filter
  pin <- chr_vec('pathways_include')
  pex <- chr_vec('pathways_exclude')
  if (length(pin)) {
    miss <- setdiff(pin, d$pathway)
    if (length(miss)) log_msg('pathways_include not found: ', paste(miss, collapse = ', '))
    d <- d[d$pathway %in% pin, , drop = FALSE]
  }
  if (length(pex)) d <- d[!d$pathway %in% pex, , drop = FALSE]

  # Conditions: condition_order selects and orders; the first one is the reference.
  conds_all <- unique(d$condition)
  cord <- chr_vec('condition_order')
  if (length(cord)) {
    miss <- setdiff(cord, conds_all)
    if (length(miss)) log_msg('condition_order levels not in the data: ', paste(miss, collapse = ', '))
    conds <- intersect(cord, conds_all)
    if (!length(conds)) fail('No condition left', paste('condition_order:', paste(cord, collapse = ', ')),
                             sprintf('Use levels of %s: %s', cond %||% 'condition', paste(conds_all, collapse = ', ')))
  } else {
    conds <- conds_all
  }
  d <- d[d$condition %in% conds, , drop = FALSE]

  list(d = d, mode = mode, conditions = conds, n_nonsig = n_nonsig,
       mapping = list(source = src, target = tgt, value = val, pathway = pw %||% NA, pvalue = pv %||% NA,
                      condition = cond %||% NA, interaction = lr_col %||% NA))
}

# Optional table with the number of cells per group (and condition).
cc_read_sizes <- function(path) {
  if (is.null(path) || !nzchar(path)) return(NULL)
  if (!file.exists(path)) fail('Group size file not found', path, 'Pass --group_sizes with an existing CSV/TSV file.')
  s <- read_table(path)
  pick <- function(cands, what, required = TRUE) {
    hit <- match(tolower(cands), tolower(colnames(s)))
    hit <- hit[!is.na(hit)]
    if (length(hit)) return(colnames(s)[hit[1]])
    if (required) fail(sprintf('Group size table has no %s column', what), paste(colnames(s), collapse = ', '),
                       sprintf('Name the column one of: %s', paste(cands, collapse = ', ')))
    NULL
  }
  g <- pick(c('group', 'cell_type', 'identity', 'celltype', 'cluster'), 'group')
  n <- pick(c('n_cells', 'n', 'cells', 'count', 'freq', 'size'), 'cell count')
  cnd <- pick(c(chr('condition_column', ''), CC_DEFAULTS$condition)[nzchar(c(chr('condition_column', ''), CC_DEFAULTS$condition))],
              'condition', required = FALSE)
  out <- data.frame(group = trimws(as.character(s[[g]])), n = cc_as_num(s[[n]]),
                    condition = if (is.null(cnd)) 'all' else trimws(as.character(s[[cnd]])),
                    stringsAsFactors = FALSE)
  out <- out[is.finite(out$n), , drop = FALSE]
  out
}

# Group filtering (include/exclude, minimum cells) and ordering. Returns the filtered
# list with $groups (ordered levels) and $sizes (group x condition, may be NULL).
cc_filter_groups <- function(x, sizes) {
  d <- x$d
  gin <- chr_vec('groups_include')
  gex <- chr_vec('groups_exclude')
  if (length(gin)) d <- d[d$source %in% gin & d$target %in% gin, , drop = FALSE]
  if (length(gex)) d <- d[!d$source %in% gex & !d$target %in% gex, , drop = FALSE]
  dropped_small <- character()
  if (!is.null(sizes)) {
    # sizes without a condition apply to every condition
    if (all(sizes$condition == 'all') && !identical(x$conditions, 'all')) {
      sizes <- do.call(rbind, lapply(x$conditions, function(cn) transform(sizes, condition = cn)))
    }
    if (identical(x$conditions, 'all')) sizes <- sizes[sizes$condition == sizes$condition[1], , drop = FALSE]
    if (identical(x$conditions, 'all')) sizes$condition <- 'all'
    sizes <- sizes[sizes$condition %in% x$conditions, , drop = FALSE]
    min_cells <- num('min_cells', 10)
    small <- unique(sizes$group[sizes$n < min_cells])
    # A group below min_cells in any condition is removed from every condition, so the
    # compared networks contain the same groups.
    if (length(small)) {
      dropped_small <- small
      log_msg(sprintf('Removed %d group(s) with fewer than %g cells in at least one condition: %s',
                      length(small), min_cells, paste(small, collapse = ', ')))
      d <- d[!d$source %in% small & !d$target %in% small, , drop = FALSE]
    }
  }
  if (!nrow(d)) fail('No interactions left after filtering',
                     'Filters: pvalue_threshold, pathways_include/exclude, groups_include/exclude, min_cells, condition_order',
                     'Relax the filters or check the group names.')
  present <- unique(c(d$source, d$target))
  base_order <- if (!is.null(sizes)) unique(c(sizes$group, present)) else present
  if (length(gin)) base_order <- c(intersect(gin, base_order), base_order)
  ord <- unique(c(intersect(chr_vec('group_order'), present), base_order))
  ord <- ord[ord %in% present]
  if (!is.null(sizes)) sizes <- sizes[sizes$group %in% ord, , drop = FALSE]
  x$d <- d
  x$groups <- ord
  x$sizes <- sizes
  x$dropped_small <- dropped_small
  x
}

# Sender x receiver values per condition (and optionally per pathway), zero-filled.
cc_aggregate <- function(d, groups, measure = 'count', mode = 'interactions', by_pathway = FALSE) {
  keys <- c('condition', if (by_pathway) 'pathway', 'source', 'target')
  d$val <- if (mode == 'interactions' && measure == 'count') 1 else d$prob
  agg <- stats::aggregate(d$val, by = d[keys], FUN = sum)
  names(agg)[ncol(agg)] <- 'value'
  panels <- unique(d[setdiff(keys, c('source', 'target'))])
  grid <- do.call(rbind, lapply(seq_len(nrow(panels)), function(i) {
    g <- expand.grid(source = groups, target = groups, stringsAsFactors = FALSE)
    for (k in names(panels)) g[[k]] <- panels[[k]][i]
    g
  }))
  out <- merge(grid, agg, by = keys, all.x = TRUE)
  out$value[is.na(out$value)] <- 0
  out
}

# Divide each condition (or panel) by its total so conditions with different numbers of
# cells or sequencing depth are compared on the share of communication.
cc_normalize <- function(a, panel_keys = 'condition') {
  how <- chr('normalize', 'none')
  if (how != 'total') return(a)
  key <- do.call(paste, c(a[panel_keys], sep = '\r'))
  tot <- tapply(a$value, key, sum)
  a$value <- ifelse(tot[key] > 0, a$value / tot[key], 0)
  a
}

CC_DISTINCT <- c('#E41A1C', '#377EB8', '#4DAF4A', '#984EA3', '#F29403', '#F781BF', '#BC9DCC', '#A65628',
                 '#54B0E4', '#222F75', '#1B9E77', '#B2DF8A', '#E3BE00', '#FB9A99', '#E7298A', '#910241',
                 '#00CDD1', '#A6CEE3', '#CE1261', '#5E4FA2', '#8CA77B', '#00441B', '#DEDC00', '#B3DE69',
                 '#8DD3C7', '#999999')

cc_group_colors <- function(groups) {
  pal <- chr('palette', 'Distinct')
  n <- length(groups)
  cols <- if (pal == 'Distinct') {
    rep_len(CC_DISTINCT, n)
  } else if (pal %in% c('Set 2', 'Dark 3', 'Viridis')) {
    grDevices::hcl.colors(max(3, n), pal)[seq_len(n)]
  } else {
    log_msg('Unknown palette ', pal, ': using Distinct')
    rep_len(CC_DISTINCT, n)
  }
  names(cols) <- groups
  custom <- unlist(param('group_colors', list()))
  if (length(custom) && !is.null(names(custom))) {
    hit <- intersect(names(custom), groups)
    cols[hit] <- custom[hit]
  }
  cols
}

# Wrap long labels on word boundaries.
cc_wrap <- function(x, width = 18) {
  vapply(x, function(s) paste(strwrap(s, width = width), collapse = '\n'), character(1), USE.NAMES = FALSE)
}

`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x
