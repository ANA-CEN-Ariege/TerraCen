#!/usr/bin/env Rscript
# =============================================================================
# delete_pj_reference_cassee.R
#
# Supprime PROPREMENT les références cassées détectées par check_pj_fichiers.R,
# c.-à-d. les lignes de la base pointant vers un fichier ABSENT du disque.
#
# Nettoyage adapté à la table :
#   - Table de PJ dédiée (la ligne n'existe QUE pour le fichier) -> DELETE ligne
#       docs_animations (toutes les actions, depuis la fusion des tables)
#       docs_contrat_foncier   / docs_contrat_agricole
#       doc_evaluation_doc_gestion
#   - URL simple colonne d'un enregistrement métier -> UPDATE ... SET col = NULL
#       doc_gestion.url_doc_gestion  (on NE supprime PAS la ligne doc_gestion)
#   - Toute autre table inconnue -> UPDATE ... SET col = NULL (jamais de DELETE)
#
# SÉCURITÉS :
#   - DRY-RUN par défaut : affiche ce qui serait fait, ne modifie RIEN.
#     Il faut APPLY=1 (ou APPLY=true) pour exécuter réellement, et, sans
#     filtre ONLY_…, TOUT=1 en plus : tout le CSV est alors traité.
#   - Re-vérifie que le fichier est TOUJOURS absent avant d'agir (sinon ignore),
#     d'après l'url, dans les Docs des DEUX instances : le test et la prod
#     partagent la base, mais chacun a son dossier Docs/, et une pièce jointe
#     n'a son fichier que dans celui de l'instance où elle a été déposée.
#     Refuse de tourner, même en DRY-RUN, si l'un de ces dossiers est
#     introuvable, illisible ou vide.
#     Une url hors « docs/ », invérifiable, est ignorée.
#   - Cible la ligne par (clé + URL exacte) ; en mode APPLY, tout tourne dans
#     UNE transaction : si une commande touche != 1 ligne -> ROLLBACK complet.
#
# ENTRÉE : le CSV produit par check_pj_fichiers.R
#     BROKEN_CSV : chemin du CSV (défaut : pj_references_cassees.csv)
# Filtres optionnels pour ne traiter QU'UNE référence :
#     ONLY_TABLE  : ne garder que cette table
#     ONLY_ROW_ID : ne garder que cette clé de ligne
#   Le filtre appliqué s'affiche en tête. Une autre variable ONLY_… (faute de
#   frappe) ou un filtre posé vide arrête le script : le filtre visé ne
#   s'appliquerait pas. Sans aucun filtre, APPLY=1 exige TOUT=1 : des filtres
#   tous perdus en route ne valent donc plus « tout traiter ». Si un seul des
#   deux se perd, l'autre s'applique seul : la ligne « Filtre : » du DRY-RUN
#   le montre. Sous sudo, poser les variables DANS la commande lancée
#   (sudo -u shiny -H bash -c '… ONLY_ROW_ID=42 APPLY=1 Rscript …') : posées
#   devant sudo, elles sont effacées sans erreur (vérifié sur le serveur).
#
# À EXÉCUTER SUR LE SERVEUR, depuis le répertoire de l'appli (ou en fixant
# DOCS_ROOT), mêmes variables d'env que TerraCen :
#     DB_HOST / DB_NAME / DB_USER / DB_PASSWORD  (DB_PORT optionnel, défaut 5432)
#     DOCS_ROOT  : dossier Docs/ de l'appli  (défaut : <cwd>/Docs) ; les Docs
#                  des deux instances se cherchent à côté de son appli
#
# Exemples :
#     # 1) Aperçu (ne modifie rien) :
#     Rscript scripts/delete_pj_reference_cassee.R
#     # 2) Une seule référence, pour de vrai :
#     ONLY_TABLE=docs_contrat_foncier ONLY_ROW_ID=42 APPLY=1 \
#       Rscript scripts/delete_pj_reference_cassee.R
#     # 3) Toutes les références cassées du CSV, pour de vrai :
#     TOUT=1 APPLY=1 Rscript scripts/delete_pj_reference_cassee.R
# =============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(RPostgres)
})

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || is.na(a)) b else a

## ---- Paramètres -------------------------------------------------------------
BROKEN_CSV  <- Sys.getenv("BROKEN_CSV", "pj_references_cassees.csv")
APPLY       <- tolower(Sys.getenv("APPLY", "0")) %in% c("1", "true", "yes", "oui")
TOUT        <- tolower(Sys.getenv("TOUT",  "0")) %in% c("1", "true", "yes", "oui")
ONLY_TABLE  <- Sys.getenv("ONLY_TABLE", "")
ONLY_ROW_ID <- Sys.getenv("ONLY_ROW_ID", "")
SCHEMA      <- "gestcons"

## Une variable ONLY_… mal orthographiée (ONLY_ROWID…) ou un filtre posé vide
## ne filtrerait rien : le traitement serait plus large que voulu, voire tout
## le CSV. On refuse.
FILTRES   <- c("ONLY_TABLE", "ONLY_ROW_ID")
env       <- Sys.getenv()
inconnues <- setdiff(grep("^only", names(env), ignore.case = TRUE, value = TRUE), FILTRES)
if (length(inconnues)) {
  stop("Variable de filtre inconnue : ", paste(inconnues, collapse = ", "),
       " (filtres reconnus : ", paste(FILTRES, collapse = ", "), ")", call. = FALSE)
}
vides <- intersect(FILTRES, names(env)[env == ""])
if (length(vides)) {
  stop("Filtre posé mais vide : ", paste(vides, collapse = ", "),
       " (lui donner une valeur, ou le retirer)", call. = FALSE)
}
## Sans aucun filtre, APPLY=1 traite TOUT le CSV : il faut le demander
## (TOUT=1). Des filtres tous perdus en route (posés devant sudo, qui les
## efface, ou sur une ligne précédente sans export) ne passent ainsi plus pour
## une demande de tout.
if (APPLY && !nzchar(ONLY_TABLE) && !nzchar(ONLY_ROW_ID) && !TOUT) {
  stop("APPLY=1 sans filtre traiterait TOUT le CSV.",
       "\n  Pour tout traiter : TOUT=1 APPLY=1. Pour une seule référence :",
       " ONLY_TABLE et ONLY_ROW_ID.",
       "\n  Sous sudo, poser les variables dans la commande lancée :",
       " posées devant sudo, elles sont effacées.", call. = FALSE)
}

## Tables où la ligne entière représente la PJ -> on SUPPRIME la ligne.
## (Toute table hors de cette liste -> on met seulement la colonne URL à NULL.)
DELETE_ROW_TABLES <- c("docs_animations",
                       "docs_contrat_foncier",    "docs_contrat_agricole",
                       "doc_evaluation_doc_gestion")

if (!file.exists(BROKEN_CSV)) {
  stop("CSV introuvable : ", BROKEN_CSV,
       "\n(lancer d'abord check_pj_fichiers.R, ou définir BROKEN_CSV)")
}

## ---- Dossiers Docs où chercher le fichier -----------------------------------
## Dossiers Docs où chercher le fichier d'une référence : DOCS_ROOT d'abord,
## puis les Docs des deux instances. Le test et la prod partagent la base, mais
## pas leurs Docs. Le Docs d'une instance se cherche à côté du chemin donné,
## liens non résolus (un Docs commun atteint par des liens reste trouvé), puis,
## s'il n'y existe pas, à côté du chemin réel. Introuvable, illisible ou vide,
## il est signalé. Même calcul dans check_pj_fichiers.R.
## Si les instances changent de nom, changer INSTANCES.
INSTANCES <- c("TerraCEN", "TerraCEN-Test")
absolu <- function(p) {                      # chemin absolu, liens NON résolus
  p <- path.expand(p)
  if (!startsWith(p, "/")) {
    ## Répertoire courant tel que tapé (PWD), si c'est bien lui : getwd(),
    ## lui, résout les liens.
    ici <- Sys.getenv("PWD")
    if (!startsWith(ici, "/") ||
        normalizePath(ici, mustWork = FALSE) != normalizePath(getwd(), mustWork = FALSE)) {
      ici <- getwd()
    }
    p <- file.path(ici, p)
  }
  p <- gsub("/+", "/", paste0(p, "/"))
  repeat { q <- gsub("/\\./", "/", p);          if (identical(q, p)) break; p <- q }
  repeat { q <- sub("/[^/]+/\\.\\./", "/", p); if (identical(q, p)) break; p <- q }
  sub("(.)/$", "\\1", p)
}
a_un_fichier <- function(d) {                # un fichier visible, à toute profondeur ?
  repeat {                                     # niveau par niveau, sans suivre les
    e <- list.files(d, full.names = TRUE)      # liens de dossiers (pas de boucle)
    if (!all(dir.exists(e))) return(TRUE)
    d <- e[!nzchar(Sys.readlink(e))]
    if (!length(d)) return(FALSE)
  }
}
etat_docs <- function(d) {
  if (!dir.exists(d)) return("introuvable")
  if (file.access(d, 5) != 0) return("illisible")
  if (!a_un_fichier(d)) return("vide")
  "ok"
}
DOCS_ROOT_DONNE <- Sys.getenv("DOCS_ROOT")
if (!nzchar(DOCS_ROOT_DONNE)) DOCS_ROOT_DONNE <- "Docs"
DOCS_ROOT_DONNE <- absolu(DOCS_ROOT_DONNE)
DOCS_ROOT       <- normalizePath(DOCS_ROOT_DONNE, mustWork = FALSE)
if (!dir.exists(DOCS_ROOT)) {
  stop("Dossier Docs introuvable : ", DOCS_ROOT,
       "\n(définir DOCS_ROOT ou lancer depuis le répertoire de l'appli)")
}
if (file.access(DOCS_ROOT, 5) != 0) stop("Dossier Docs illisible : ", DOCS_ROOT)
PARENTS <- unique(dirname(dirname(c(DOCS_ROOT_DONNE, DOCS_ROOT))))
docs_instance <- function(inst) {            # chemin et état du Docs d'une instance
  cand <- file.path(PARENTS, inst, "Docs")
  etat <- vapply(cand, etat_docs, character(1), USE.NAMES = FALSE)
  i <- match(TRUE, etat != "introuvable", nomatch = 1L)
  c(cand[i], etat[i])
}
V       <- vapply(INSTANCES, docs_instance, character(2), USE.NAMES = FALSE)
VOISINS <- V[1, ]
etats   <- V[2, ]
DOCS_CONSULTES <- unique(normalizePath(c(DOCS_ROOT, VOISINS[etats == "ok"]),
                                       mustWork = FALSE))
DOCS_MANQUANTS <- sprintf("%s (%s)", VOISINS[etats != "ok"], etats[etats != "ok"])
if (length(DOCS_MANQUANTS)) {
  stop("Docs d'instance introuvable, illisible ou vide : ",
       paste(DOCS_MANQUANTS, collapse = ", "),
       "\n  Une pièce jointe déposée depuis cette instance paraîtrait absente :",
       " rien n'est fait, même en DRY-RUN.",
       "\n  (À lancer sur le serveur, où les deux Docs existent ;",
       " un Docs vide est peut-être à restaurer.)", call. = FALSE)
}

## ---- Connexion --------------------------------------------------------------
need    <- c("DB_HOST", "DB_NAME", "DB_USER", "DB_PASSWORD")
missing <- need[Sys.getenv(need) == ""]
if (length(missing)) {
  stop("Variables d'environnement manquantes : ", paste(missing, collapse = ", "))
}
con <- dbConnect(
  RPostgres::Postgres(),
  host     = Sys.getenv("DB_HOST"),
  dbname   = Sys.getenv("DB_NAME"),
  port     = as.integer(Sys.getenv("DB_PORT", "5432")),
  user     = Sys.getenv("DB_USER"),
  password = Sys.getenv("DB_PASSWORD")
)
on.exit(dbDisconnect(con), add = TRUE)

qi <- function(x) as.character(DBI::dbQuoteIdentifier(con, x))
ql <- function(x) as.character(DBI::dbQuoteLiteral(con, x))

## Colonne servant de clé de ligne (identique à check_pj_fichiers.R :
## `id` si présente, sinon 1re colonne en *_id).
all_cols <- dbGetQuery(con, sprintf(
  "SELECT table_name, column_name FROM information_schema.columns
   WHERE table_schema = '%s';", SCHEMA))
cols_by_table <- split(all_cols$column_name, all_cols$table_name)
id_col_for <- function(tbl) {
  cs <- cols_by_table[[tbl]] %||% character(0)
  if ("id" %in% cs) return("id")
  fk <- cs[grepl("_id$", cs)]
  if (length(fk)) return(fk[1])
  NA_character_
}

## ---- Lecture et filtrage du CSV ---------------------------------------------
df <- read.csv(BROKEN_CSV, colClasses = "character",
               stringsAsFactors = FALSE, encoding = "UTF-8")
req <- c("table", "column", "row_id", "url", "full_path")
if (!all(req %in% names(df))) {
  stop("Colonnes attendues manquantes dans le CSV : ",
       paste(setdiff(req, names(df)), collapse = ", "))
}
n_csv <- nrow(df)
if (nzchar(ONLY_TABLE))  df <- df[df$table  %in% ONLY_TABLE, , drop = FALSE]
if (nzchar(ONLY_ROW_ID)) df <- df[df$row_id %in% ONLY_ROW_ID, , drop = FALSE]
actifs <- FILTRES[nzchar(Sys.getenv(FILTRES))]
FILTRE <- if (length(actifs)) {
  sprintf("%s (%d ligne(s) sur %d dans le CSV)",
          paste0(actifs, "=", Sys.getenv(actifs), collapse = ", "), nrow(df), n_csv)
} else {
  sprintf("aucun : tout le CSV (%d ligne(s))", n_csv)
}

cat(sprintf("Mode : %s\n", if (APPLY) "APPLY (modifications réelles)" else "DRY-RUN (aucune modification)"))
cat(sprintf("Base : %s@%s\n", Sys.getenv("DB_NAME"), Sys.getenv("DB_HOST")))
cat(sprintf("Dossiers Docs consultés : %s\n", paste(DOCS_CONSULTES, collapse = ", ")))
cat(sprintf("Filtre : %s\n", FILTRE))
cat(sprintf("Références cassées à traiter (CSV filtré) : %d\n\n", nrow(df)))
if (nrow(df) == 0) { cat("Rien à faire.\n"); quit(save = "no") }

## ---- Construction des ordres SQL --------------------------------------------
plans <- list()
skipped <- 0L
for (i in seq_len(nrow(df))) {
  tbl <- df$table[i]; col <- df$column[i]
  rid <- df$row_id[i]; url <- df$url[i]; fp <- df$full_path[i]

  # Sécurité 1 : le fichier est-il réellement toujours absent, de TOUS les
  # dossiers Docs consultés ? On repart de l'url (la valeur en base), pas
  # seulement du chemin noté dans le CSV.
  u <- gsub("\\\\", "/", url)
  if (is.na(u) || !grepl("^/?docs/", u)) {
    cat(sprintf("  IGNORÉ  %s#%s : url hors docs/, absence invérifiable (%s)\n", tbl, rid, url))
    skipped <- skipped + 1L; next
  }
  ou <- file.path(DOCS_CONSULTES, sub("^/?docs/", "", u))
  if (!is.na(fp) && nzchar(fp)) ou <- c(ou, fp)
  trouve <- ou[file.exists(ou)]
  if (length(trouve)) {
    cat(sprintf("  IGNORÉ  %s#%s : le fichier existe (%s)\n", tbl, rid, trouve[1])); skipped <- skipped + 1L; next
  }
  # Sécurité 2 : clé de ligne identifiable ?
  idcol <- id_col_for(tbl)
  if (is.na(idcol) || is.na(rid) || !nzchar(rid)) {
    cat(sprintf("  IGNORÉ  %s : clé de ligne indéterminée\n", tbl)); skipped <- skipped + 1L; next
  }

  tbl_ref <- paste0(SCHEMA, ".", qi(tbl))
  where   <- sprintf('%s::text = %s AND %s = %s',
                     qi(idcol), ql(rid), qi(col), ql(url))
  if (tbl %in% DELETE_ROW_TABLES) {
    action <- "DELETE ligne"
    sql    <- sprintf("DELETE FROM %s WHERE %s;", tbl_ref, where)
  } else {
    action <- sprintf("UPDATE %s -> NULL", col)
    sql    <- sprintf("UPDATE %s SET %s = NULL WHERE %s;", tbl_ref, qi(col), where)
  }
  plans[[length(plans) + 1]] <- list(tbl = tbl, rid = rid, action = action, sql = sql)
}

if (length(plans) == 0) { cat(sprintf("\nAucune action (ignorés : %d).\n", skipped)); quit(save = "no") }

cat("Actions prévues :\n")
for (p in plans) cat(sprintf("  [%s]  %s#%s\n      %s\n", p$action, p$tbl, p$rid, p$sql))
cat("\n")

## ---- Exécution --------------------------------------------------------------
if (!APPLY) {
  cat("DRY-RUN : rien n'a été modifié.\n")
  cat(sprintf("Pour exécuter : relancer avec %s (idéalement après une sauvegarde).\n",
              if (length(actifs)) "APPLY=1 et les mêmes filtres" else "TOUT=1 APPLY=1"))
  if (!length(actifs)) {
    cat("Pour une seule référence : ONLY_TABLE et ONLY_ROW_ID, posés dans la commande",
        "lancée par sudo (posés devant sudo, ils sont effacés).\n")
  }
  quit(save = "no")
}

dbBegin(con)
ok <- TRUE
done <- 0L
tryCatch({
  for (p in plans) {
    n <- dbExecute(con, p$sql)
    if (n == 1L) {
      cat(sprintf("  OK     %s#%s (%s)\n", p$tbl, p$rid, p$action)); done <- done + 1L
    } else if (n == 0L) {
      cat(sprintf("  0 ligne %s#%s : la clé/URL ne correspond plus, ignoré.\n", p$tbl, p$rid))
    } else {
      stop(sprintf("ANORMAL : %d lignes touchées pour %s#%s -> ROLLBACK.", n, p$tbl, p$rid))
    }
  }
}, error = function(e) { ok <<- FALSE; cat("\nERREUR : ", conditionMessage(e), "\n") })

if (ok) {
  dbCommit(con)
  cat(sprintf("\nTerminé. Références nettoyées : %d | ignorées : %d.\n", done, skipped))
} else {
  dbRollback(con)
  cat("\nAucune modification appliquée (transaction annulée).\n")
}
