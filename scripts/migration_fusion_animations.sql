-- =============================================================================
-- Actions : une seule table pour tous les domaines, gestcons.animations
-- =============================================================================
-- Les actions vivaient dans deux familles de tables : animation_fonciere pour
-- les actions foncières, animation_contrat_agricole pour les agricoles, chacune
-- avec ses tables de liens et de documents. Elles n'en forment plus qu'une, et
-- le domaine de l'action devient une colonne :
--
--   avant                                   après
--   animation_fonciere                  ┐
--   animation_contrat_agricole          ┘-> animations (+ domaine_animation_id)
--   animation_fonciere_parcelles        ┐
--   animation_contrat_agricole_parcelles┘-> animation_parcelles
--   animation_fonciere_utilisateur       -> animation_utilisateurs
--   animation_fonciere_acteurs          ┐
--   animation_contrat_agricole_acteurs  ┘-> animation_acteurs
--   docs_animation_fonciere             ┐
--   docs_animation_agricole             ┘-> docs_animations
--
-- Domaines, nouveau dictionnaire gestcons.dico_domaine_animation :
--   1 Foncière, 2 Agricole, 3 Partenariat, 4 Veille-surveillance site,
--   5 Travaux de restauration.
-- domaine_animation_id est NOT NULL, DEFAULT 1 (Foncière).
--
-- COMMENT
--   - Les tables foncières sont RENOMMÉES, pas recopiées : elles gardent leurs
--     lignes, leurs numéros, leur séquence, leur déclencheur d'audit, leurs
--     droits, et les vues d'Analyses qui les lisent les suivent. Les
--     contraintes et les séquences prennent le nouveau nom.
--   - Les actions agricoles y sont RECOPIÉES, avec leurs liens aux parcelles et
--     aux acteurs et leurs documents, au domaine Agricole. Elles GARDENT LEUR
--     NUMÉRO : au 2026-12-18, les deux tables ne se chevauchent pas (agricoles
--     3 à 28, foncières 40 à 221 ; documents agricoles 6 à 10, fonciers 39 à
--     88). Le script le vérifie ligne à ligne ; un numéro déjà pris chez les
--     foncières en recevrait un nouveau, affiché à la fin (aucun attendu).
--   - Une action agricole perd deux choses, vérifiées vides avant de partir :
--     interlocuteur (jamais rempli ; le script s'arrête s'il l'est) et l'heure
--     de sa date (toutes à minuit ; le script s'arrête sinon).
--   - Les FICHIERS ne bougent pas : chaque document garde son url
--     (docs/animation_A_27/…, docs/animation_F_119/…), et l'application lit le
--     chemin dans l'url.
--   - La recopie n'est pas journalisée : le déclencheur d'audit est suspendu
--     le temps de l'INSERT. Le journal garde ses anciennes lignes sous les
--     anciens noms de table ; les nouvelles s'écrivent sous « animations ».
--   - Les quatre tables agricoles sont ensuite SUPPRIMÉES, après contrôle que
--     chacune de leurs lignes se retrouve à l'identique dans les nouvelles.
--
-- LA PRODUCTION RESTE EN SERVICE. Test et production partagent cette base,
-- et la v3.12 en production lit et écrit les anciens noms. Neuf VUES DE
-- COMPATIBILITÉ portent donc ces noms, le temps que la production passe à la
-- version suivante :
--   - animation_fonciere, ses liens et ses documents montrent les actions de
--     tout domaine SAUF Agricole ; animation_contrat_agricole et les siens,
--     celles du domaine Agricole ;
--   - la v3.12 y écrit comme avant (vues simples, donc modifiables) : une
--     action qu'elle crée côté foncier prend le domaine Foncière (défaut de la
--     colonne), côté agricole le domaine Agricole (défaut de la vue) ;
--   - elle voit les actions des nouveaux domaines, créées depuis le test,
--     comme des actions foncières, et peut les modifier sans toucher à leur
--     domaine.
-- Elles se suppriment par scripts/migration_fusion_animations_nettoyage.sql,
-- À PASSER SEULEMENT APRÈS le déploiement en production de la version qui
-- lit animations.
--
-- Mis à jour au passage :
--   - gestcons.tg_audit_log() : la branche « animations » remplace les deux
--     anciennes (rattachement d'une action à ses sites par ses parcelles) ;
--   - v_analyses_animations et v_analyses_animations_parcelles : elles lisent
--     les nouvelles tables, comptent donc aussi les actions agricoles, et
--     gagnent une colonne domaine, en dernier. Blocs recopiés à l'identique de
--     scripts/analyse_role_lecture.sql (référence, à ne JAMAIS rejouer).
--
-- REMPLACE scripts/migration_domaines_action.sql (commit eb83ded), jamais
-- passé et retiré du dépôt : le script s'arrête s'il trouve sa trace.
--
-- Pas rejouable : un second passage s'arrête sur « déjà passée », sans rien
-- toucher. Tout se fait en une transaction : une erreur n'a aucun effet.
-- Elle s'arrête aussi, avant tout verrou, si la fonction d'audit, les deux
-- vues d'Analyses ou les colonnes des tables agricoles ne sont plus celles du
-- 2026-12-19, pour lesquelles elle a été écrite et essayée.
--
-- VERROUS. La transaction tient en ACCESS EXCLUSIVE, jusqu'à son COMMIT
-- (2,8 s à l'essai du 2026-12-18, lancée depuis le Mac) : les neuf tables
-- d'actions, et parcelles_base, dico_type_action_animation et
-- dico_acteurs_fonciers_agricoles, dont la suppression des tables agricoles
-- retire des clés étrangères. Toute l'application, production comprise,
-- attend le temps de la transaction : carte, sites, contrats, actions,
-- Analyses. Elle prend tous ces verrous d'emblée, parcelles_base en premier,
-- et abandonne au bout de 5 s si une autre session en tient un : rien n'est
-- alors fait, il suffit de relancer. Si la connexion tombe en cours de route,
-- le serveur abandonne la transaction après 15 s d'inactivité, sans rien
-- faire, au lieu de garder ses verrous jusqu'à deux heures. La sortie ne
-- passe pas par le pager de psql, qui attendrait une touche, verrous tenus.
--
-- RETOUR ARRIÈRE : scripts/migration_fusion_animations_retour.sql, marche à
-- suivre dans son en-tête. Essayé le 2026-12-19 sur une copie locale de la
-- base : après migration puis retour, schéma, données et séquences sont
-- revenus à l'identique.
--
-- À passer depuis le Mac, dans /Users/claude/Developpements/TerraCen, à une
-- heure creuse :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   # 1. sauvegarde, dans scripts/local/ (non versionné) : les neuf tables et
--   #    les deux vues d'Analyses telles qu'avant. L'ancienne tg_audit_log est
--   #    dans scripts/migration_fusion_parcelles.sql (identique, sauf ses deux
--   #    branches d'actions, citées en section 7).
--   PGPASSWORD="$DB_PASSWORD" pg_dump -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -Fc -t 'gestcons.animation_*' -t 'gestcons.docs_animation_*' -t 'gestcons.v_analyses_animations*' \
--     -f scripts/local/sauvegarde_actions_avant_fusion.dump
--   # 2. la migration
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_fusion_animations.sql
-- =============================================================================

-- Rien ne doit attendre une touche pendant que la transaction tient ses verrous.
\pset pager off

BEGIN;

-- Si une session tient l'une des tables, échouer vite plutôt que de bloquer
-- l'application derrière soi.
SET LOCAL lock_timeout = '5s';
-- Si la connexion tombe, ne pas garder les verrous : entre deux instructions,
-- le serveur n'attend normalement qu'un aller-retour réseau.
SET LOCAL idle_in_transaction_session_timeout = '15s';

-- ---------------------------------------------------------------------------
-- 0. Préalables
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  t text;
  chemin text := current_setting('search_path');
BEGIN
  IF to_regclass('gestcons.animations') IS NOT NULL THEN
    RAISE EXCEPTION 'migration déjà passée : gestcons.animations existe';
  END IF;
  IF to_regclass('gestcons.dico_domaine_action') IS NOT NULL
     OR EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema = 'gestcons' AND table_name = 'animation_fonciere'
                   AND column_name = 'domaine_id') THEN
    RAISE EXCEPTION 'scripts/migration_domaines_action.sql (eb83ded) a été passé : à défaire avant cette migration';
  END IF;
  FOREACH t IN ARRAY ARRAY['animation_fonciere', 'animation_fonciere_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'docs_animation_fonciere', 'animation_contrat_agricole',
                           'animation_contrat_agricole_parcelles',
                           'animation_contrat_agricole_acteurs', 'docs_animation_agricole'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_class
                    WHERE relnamespace = 'gestcons'::regnamespace
                      AND relname = t AND relkind = 'r') THEN
      RAISE EXCEPTION 'gestcons.% n''est pas une table : état inattendu', t;
    END IF;
  END LOOP;
  -- Les sections 7 et 8 réécrivent la fonction d'audit et les deux vues
  -- d'Analyses à partir de leur version du 2026-12-19 (empreintes ci-dessous) :
  -- un changement fait depuis serait écrasé sans bruit.
  IF md5(pg_get_functiondef('gestcons.tg_audit_log()'::regprocedure))
     <> 'a5ac60279998e2f71d0f1de5c31760cf' THEN
    RAISE EXCEPTION 'gestcons.tg_audit_log() a changé depuis le 2026-12-19 : reporter le changement en section 7 (et dans le retour) avant de passer la migration';
  END IF;
  -- Empreintes calculées avec le chemin de recherche par défaut : un nom de la
  -- définition n'est préfixé de son schéma que s'il n'est pas dans le chemin.
  PERFORM set_config('search_path', '"$user", public', true);
  IF md5(pg_get_viewdef('gestcons.v_analyses_animations'::regclass))
       <> '488db7e70c5540d70e1bc3e5f81d7c9d'
     OR md5(pg_get_viewdef('gestcons.v_analyses_animations_parcelles'::regclass))
       <> '54e072e48c0d5609c30598ca049fe227' THEN
    RAISE EXCEPTION 'les vues d''Analyses des actions ont changé depuis le 2026-12-19 : reporter le changement en section 8 (et dans le retour) avant de passer la migration';
  END IF;
  PERFORM set_config('search_path', chemin, true);
END $$;

-- Les lignes agricoles sont recopiées colonne par colonne (section 4) : une
-- colonne ajoutée depuis le 2026-12-19 y serait perdue sans bruit.
DO $$
DECLARE
  ecarts text;
BEGIN
  WITH attendu (tbl, col, typ) AS (VALUES
    ('animation_contrat_agricole', 'id', 'integer'),
    ('animation_contrat_agricole', 'type_action_id', 'integer'),
    ('animation_contrat_agricole', 'interlocuteur', 'character varying(255)'),
    ('animation_contrat_agricole', 'date', 'timestamp without time zone'),
    ('animation_contrat_agricole', 'description', 'text'),
    ('animation_contrat_agricole', 'cree_par', 'character varying(50)'),
    ('animation_contrat_agricole', 'date_creation', 'timestamp without time zone'),
    ('animation_contrat_agricole', 'modifie_par', 'character varying(50)'),
    ('animation_contrat_agricole', 'date_modification', 'timestamp without time zone'),
    ('animation_contrat_agricole_acteurs', 'acteur_id', 'integer'),
    ('animation_contrat_agricole_acteurs', 'animation_id', 'integer'),
    ('animation_contrat_agricole_parcelles', 'animation_id', 'integer'),
    ('animation_contrat_agricole_parcelles', 'parcelle_id', 'integer'),
    ('docs_animation_agricole', 'id', 'integer'),
    ('docs_animation_agricole', 'animation_id', 'integer'),
    ('docs_animation_agricole', 'nom_fichier', 'character varying(255)'),
    ('docs_animation_agricole', 'url', 'character varying(255)'),
    ('docs_animation_agricole', 'type_document', 'character varying(100)'),
    ('docs_animation_agricole', 'date_creation', 'date'),
    ('docs_animation_agricole', 'remarque', 'text')
  ), present AS (
    SELECT c.relname::text AS tbl, a.attname::text AS col,
           format_type(a.atttypid, a.atttypmod) AS typ
      FROM pg_attribute a
      JOIN pg_class c ON c.oid = a.attrelid
     WHERE c.relnamespace = 'gestcons'::regnamespace
       AND c.relname IN ('animation_contrat_agricole', 'animation_contrat_agricole_acteurs',
                         'animation_contrat_agricole_parcelles', 'docs_animation_agricole')
       AND a.attnum > 0 AND NOT a.attisdropped
  )
  SELECT string_agg(ecart, ', ' ORDER BY ecart) INTO ecarts FROM (
    SELECT format('%s.%s %s en plus', tbl, col, typ) AS ecart
      FROM (SELECT * FROM present EXCEPT SELECT * FROM attendu) x
    UNION ALL
    SELECT format('%s.%s %s manquante', tbl, col, typ)
      FROM (SELECT * FROM attendu EXCEPT SELECT * FROM present) y) z;
  IF ecarts IS NOT NULL THEN
    RAISE EXCEPTION 'les tables agricoles ont changé depuis le 2026-12-19 (%) : adapter la migration (et le retour) avant de la passer', ecarts;
  END IF;
END $$;

-- Personne n'écrit dans les tables d'actions pendant la fusion. Elles sont
-- renommées ou supprimées plus bas, ce qui demande ce verrou de toute façon :
-- le prendre d'emblée, sur toutes, évite de s'arrêter à mi-chemin.
-- parcelles_base et les deux dictionnaires viennent EN PREMIER : les DROP de
-- la section 5 leur retirent les déclencheurs des clés étrangères agricoles,
-- ce qui les verrouille aussi. Une transaction de l'application qui lit les
-- parcelles puis les actions (la suppression d'un site, en v3.12) attend alors
-- la migration, au lieu de s'interbloquer avec elle. Les vues d'Analyses ne
-- sont pas dans la liste : verrouiller une vue verrouille aussi toutes les
-- tables qu'elle lit. Leur CREATE OR REPLACE (section 8) les prend au passage.
LOCK TABLE gestcons.parcelles_base,
           gestcons.dico_type_action_animation,
           gestcons.dico_acteurs_fonciers_agricoles,
           gestcons.animation_fonciere,
           gestcons.animation_fonciere_parcelles,
           gestcons.animation_fonciere_utilisateur,
           gestcons.animation_fonciere_acteurs,
           gestcons.docs_animation_fonciere,
           gestcons.animation_contrat_agricole,
           gestcons.animation_contrat_agricole_parcelles,
           gestcons.animation_contrat_agricole_acteurs,
           gestcons.docs_animation_agricole
  IN ACCESS EXCLUSIVE MODE;

-- Ce qu'une action agricole ne peut pas emporter.
DO $$
DECLARE
  ids text;
BEGIN
  SELECT string_agg(id::text, ', ' ORDER BY id) INTO ids
    FROM gestcons.animation_contrat_agricole
   WHERE NULLIF(btrim(interlocuteur), '') IS NOT NULL;
  IF ids IS NOT NULL THEN
    RAISE EXCEPTION 'actions agricoles avec un interlocuteur (n° %) : le reporter dans leur description avant la fusion', ids;
  END IF;
  SELECT string_agg(id::text, ', ' ORDER BY id) INTO ids
    FROM gestcons.animation_contrat_agricole
   WHERE date <> date_trunc('day', date);
  IF ids IS NOT NULL THEN
    RAISE EXCEPTION 'actions agricoles datées avec une heure (n° %) : la colonne date de animations n''en garde pas', ids;
  END IF;
END $$;

-- Les comptes d'avant, pour le contrôle final.
CREATE TEMP TABLE fusion_comptes ON COMMIT DROP AS
SELECT (SELECT count(*) FROM gestcons.animation_fonciere)                   AS actions_f,
       (SELECT count(*) FROM gestcons.animation_contrat_agricole)           AS actions_a,
       (SELECT count(*) FROM gestcons.animation_fonciere_parcelles)         AS parcelles_f,
       (SELECT count(*) FROM gestcons.animation_contrat_agricole_parcelles) AS parcelles_a,
       (SELECT count(*) FROM gestcons.animation_fonciere_utilisateur)       AS utilisateurs,
       (SELECT count(*) FROM gestcons.animation_fonciere_acteurs)           AS acteurs_f,
       (SELECT count(*) FROM gestcons.animation_contrat_agricole_acteurs)   AS acteurs_a,
       (SELECT count(*) FROM gestcons.docs_animation_fonciere)              AS docs_f,
       (SELECT count(*) FROM gestcons.docs_animation_agricole)              AS docs_a;

-- ---------------------------------------------------------------------------
-- 1. Le dictionnaire des domaines
-- ---------------------------------------------------------------------------
CREATE TABLE gestcons.dico_domaine_animation (
  id      integer      PRIMARY KEY,
  libelle varchar(255) NOT NULL UNIQUE
);

INSERT INTO gestcons.dico_domaine_animation (id, libelle) VALUES
  (1, 'Foncière'),
  (2, 'Agricole'),
  (3, 'Partenariat'),
  (4, 'Veille-surveillance site'),
  (5, 'Travaux de restauration');

-- Le commentaire note aussi où en étaient les deux séquences agricoles, qui
-- disparaissent en section 5 : un retour arrière
-- (scripts/migration_fusion_animations_retour.sql) les fait repartir de là,
-- et ne redonne ainsi aucun numéro agricole déjà attribué.
DO $$
BEGIN
  EXECUTE format('COMMENT ON TABLE gestcons.dico_domaine_animation IS %L',
    'Dictionnaire des domaines d''une action (animations.domaine_animation_id) : Foncière, Agricole, Partenariat, Veille-surveillance site, Travaux de restauration. L''application les propose dans l''ordre des id. '
    || format('Séquences agricoles à la fusion : actions %s, documents %s.',
              (SELECT last_value FROM gestcons.animation_contrat_agricole_id_seq),
              (SELECT last_value FROM gestcons.docs_animation_agricole_id_seq)));
END $$;

ALTER TABLE gestcons.dico_domaine_animation OWNER TO adminsig;
-- Lu par l'application, et par shiny_lecteur comme les autres dictionnaires
-- des actions.
GRANT SELECT ON gestcons.dico_domaine_animation TO shiny, shiny_lecteur;

-- ---------------------------------------------------------------------------
-- 2. Les tables foncières prennent les nouveaux noms
-- ---------------------------------------------------------------------------
ALTER TABLE gestcons.animation_fonciere RENAME TO animations;
ALTER SEQUENCE gestcons.animation_fonciere_id_seq RENAME TO animations_id_seq;
ALTER TABLE gestcons.animations RENAME CONSTRAINT animation_fonciere_pkey TO animations_pkey;
ALTER TABLE gestcons.animations RENAME CONSTRAINT animation_fonciere_type_action_id_fkey
  TO animations_type_action_id_fkey;

ALTER TABLE gestcons.animation_fonciere_parcelles RENAME TO animation_parcelles;
ALTER TABLE gestcons.animation_parcelles RENAME CONSTRAINT animation_fonciere_parcelles_pkey
  TO animation_parcelles_pkey;
ALTER TABLE gestcons.animation_parcelles RENAME CONSTRAINT animation_fonciere_parcelles_animation_id_fkey
  TO animation_parcelles_animation_id_fkey;
ALTER TABLE gestcons.animation_parcelles RENAME CONSTRAINT animation_fonciere_parcelles_parcelle_id_fkey
  TO animation_parcelles_parcelle_id_fkey;

ALTER TABLE gestcons.animation_fonciere_utilisateur RENAME TO animation_utilisateurs;
ALTER TABLE gestcons.animation_utilisateurs RENAME CONSTRAINT animation_fonciere_utilisateur_pkey
  TO animation_utilisateurs_pkey;
ALTER TABLE gestcons.animation_utilisateurs RENAME CONSTRAINT animation_fonciere_utilisateur_animation_id_fkey
  TO animation_utilisateurs_animation_id_fkey;
ALTER TABLE gestcons.animation_utilisateurs RENAME CONSTRAINT animation_fonciere_utilisateur_utilisateur_id_fkey
  TO animation_utilisateurs_utilisateur_id_fkey;

ALTER TABLE gestcons.animation_fonciere_acteurs RENAME TO animation_acteurs;
ALTER TABLE gestcons.animation_acteurs RENAME CONSTRAINT animation_fonciere_acteurs_pkey
  TO animation_acteurs_pkey;
ALTER TABLE gestcons.animation_acteurs RENAME CONSTRAINT animation_fonciere_acteurs_acteur_id_fkey
  TO animation_acteurs_acteur_id_fkey;
ALTER TABLE gestcons.animation_acteurs RENAME CONSTRAINT animation_fonciere_acteurs_animation_id_fkey
  TO animation_acteurs_animation_id_fkey;

ALTER TABLE gestcons.docs_animation_fonciere RENAME TO docs_animations;
ALTER SEQUENCE gestcons.docs_animation_fonciere_id_seq RENAME TO docs_animations_id_seq;
ALTER TABLE gestcons.docs_animations RENAME CONSTRAINT docs_animation_fonciere_pkey
  TO docs_animations_pkey;
ALTER TABLE gestcons.docs_animations RENAME CONSTRAINT docs_animation_fonciere_animation_id_fkey
  TO docs_animations_animation_id_fkey;

-- ---------------------------------------------------------------------------
-- 3. Le domaine
-- ---------------------------------------------------------------------------
-- Le défaut s'applique aux actions foncières déjà là, et à toute action créée
-- par un code qui ne nomme pas la colonne.
ALTER TABLE gestcons.animations
  ADD COLUMN domaine_animation_id integer NOT NULL DEFAULT 1
    CONSTRAINT animations_domaine_animation_id_fkey
    REFERENCES gestcons.dico_domaine_animation (id);

COMMENT ON TABLE gestcons.animations IS
  'Actions menées par le CEN, tous domaines (domaine_animation_id) : foncière, agricole, partenariat, veille-surveillance de site, travaux de restauration. Réunit depuis scripts/migration_fusion_animations.sql les anciennes animation_fonciere (renommée) et animation_contrat_agricole (recopiée, numéros gardés).';
COMMENT ON COLUMN gestcons.animations.type_action_id IS
  'Type d''action (dico_type_action_animation), le même pour tous les domaines';
COMMENT ON COLUMN gestcons.animations.domaine_animation_id IS
  'Domaine de l''action (dico_domaine_animation) ; 1 Foncière par défaut';

COMMENT ON TABLE gestcons.animation_parcelles IS
  'Table de liaison entre les actions (animations) et les parcelles concernées';
COMMENT ON COLUMN gestcons.animation_parcelles.animation_id IS
  'Identifiant de l''action (animations)';
COMMENT ON TABLE gestcons.animation_utilisateurs IS
  'Utilisateurs du CEN impliqués dans une action (animations), quel que soit son domaine';
COMMENT ON TABLE gestcons.animation_acteurs IS
  'Acteurs (propriétaires, exploitants) concernés par une action (animations)';
COMMENT ON TABLE gestcons.docs_animations IS
  'Documents liés à une action (animations) : comptes-rendus, photos, courriers… Le fichier est à l''url, relative au dossier Docs de l''instance.';
COMMENT ON COLUMN gestcons.docs_animations.animation_id IS
  'Référence vers l''action (animations)';

-- ---------------------------------------------------------------------------
-- 4. Les actions agricoles rejoignent les autres
-- ---------------------------------------------------------------------------
-- Numéro gardé, sauf s'il est déjà pris chez les foncières (aucun cas au
-- 2026-12-18) : il en reçoit alors un nouveau de la séquence.
CREATE TEMP TABLE fusion_actions ON COMMIT DROP AS
SELECT a.id AS ancien_id,
       CASE WHEN EXISTS (SELECT 1 FROM gestcons.animations f WHERE f.id = a.id)
            THEN nextval('gestcons.animations_id_seq')::int
            ELSE a.id END AS nouvel_id
  FROM gestcons.animation_contrat_agricole a
 ORDER BY a.id;

-- Même règle pour les documents.
CREATE TEMP TABLE fusion_docs ON COMMIT DROP AS
SELECT d.id AS ancien_id,
       CASE WHEN EXISTS (SELECT 1 FROM gestcons.docs_animations f WHERE f.id = d.id)
            THEN nextval('gestcons.docs_animations_id_seq')::int
            ELSE d.id END AS nouvel_id
  FROM gestcons.docs_animation_agricole d
 ORDER BY d.id;

-- La recopie n'est pas une action d'un utilisateur : pas de ligne d'audit.
ALTER TABLE gestcons.animations DISABLE TRIGGER trg_audit;

INSERT INTO gestcons.animations
       (id, type_action_id, date, description, domaine_animation_id,
        cree_par, date_creation, modifie_par, date_modification)
SELECT f.nouvel_id, a.type_action_id, a.date::date, a.description, 2,
       a.cree_par, a.date_creation, a.modifie_par, a.date_modification
  FROM gestcons.animation_contrat_agricole a
  JOIN fusion_actions f ON f.ancien_id = a.id
 ORDER BY a.id;

ALTER TABLE gestcons.animations ENABLE TRIGGER trg_audit;

INSERT INTO gestcons.animation_parcelles (animation_id, parcelle_id)
SELECT f.nouvel_id, l.parcelle_id
  FROM gestcons.animation_contrat_agricole_parcelles l
  JOIN fusion_actions f ON f.ancien_id = l.animation_id;

INSERT INTO gestcons.animation_acteurs (acteur_id, animation_id)
SELECT l.acteur_id, f.nouvel_id
  FROM gestcons.animation_contrat_agricole_acteurs l
  JOIN fusion_actions f ON f.ancien_id = l.animation_id;

INSERT INTO gestcons.docs_animations
       (id, animation_id, nom_fichier, url, type_document, date_creation, remarque)
SELECT fd.nouvel_id, fa.nouvel_id, d.nom_fichier, d.url, d.type_document,
       d.date_creation, d.remarque
  FROM gestcons.docs_animation_agricole d
  JOIN fusion_docs    fd ON fd.ancien_id = d.id
  JOIN fusion_actions fa ON fa.ancien_id = d.animation_id
 ORDER BY d.id;

-- Les séquences restent au-delà de tout numéro en place (elles le sont déjà :
-- 275 et 108 au 2026-12-18).
SELECT setval('gestcons.animations_id_seq',
              GREATEST((SELECT max(id) FROM gestcons.animations),
                       (SELECT last_value FROM gestcons.animations_id_seq)));
SELECT setval('gestcons.docs_animations_id_seq',
              GREATEST((SELECT max(id) FROM gestcons.docs_animations),
                       (SELECT last_value FROM gestcons.docs_animations_id_seq)));

-- Chaque ligne agricole se retrouve à l'identique avant qu'on supprime sa
-- table.
DO $$
DECLARE
  n bigint;
BEGIN
  SELECT count(*) INTO n FROM (
    SELECT f.nouvel_id, a.type_action_id, a.date::date, a.description,
           a.cree_par, a.date_creation, a.modifie_par, a.date_modification
      FROM gestcons.animation_contrat_agricole a
      JOIN fusion_actions f ON f.ancien_id = a.id
    EXCEPT
    SELECT id, type_action_id, date, description,
           cree_par, date_creation, modifie_par, date_modification
      FROM gestcons.animations WHERE domaine_animation_id = 2) x;
  IF n > 0 THEN RAISE EXCEPTION '% action(s) agricole(s) mal recopiée(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    SELECT f.nouvel_id, l.parcelle_id
      FROM gestcons.animation_contrat_agricole_parcelles l
      JOIN fusion_actions f ON f.ancien_id = l.animation_id
    EXCEPT
    SELECT animation_id, parcelle_id FROM gestcons.animation_parcelles) x;
  IF n > 0 THEN RAISE EXCEPTION '% lien(s) agricole(s) aux parcelles mal recopié(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    SELECT l.acteur_id, f.nouvel_id
      FROM gestcons.animation_contrat_agricole_acteurs l
      JOIN fusion_actions f ON f.ancien_id = l.animation_id
    EXCEPT
    SELECT acteur_id, animation_id FROM gestcons.animation_acteurs) x;
  IF n > 0 THEN RAISE EXCEPTION '% lien(s) agricole(s) aux acteurs mal recopié(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    SELECT fd.nouvel_id, fa.nouvel_id, d.nom_fichier, d.url, d.type_document,
           d.date_creation, d.remarque
      FROM gestcons.docs_animation_agricole d
      JOIN fusion_docs    fd ON fd.ancien_id = d.id
      JOIN fusion_actions fa ON fa.ancien_id = d.animation_id
    EXCEPT
    SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
      FROM gestcons.docs_animations) x;
  IF n > 0 THEN RAISE EXCEPTION '% document(s) agricole(s) mal recopié(s)', n; END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 5. Les tables agricoles disparaissent
-- ---------------------------------------------------------------------------
-- Sans CASCADE : si un objet les lisait encore, la suppression échouerait et
-- la transaction serait annulée. Leur séquence part avec la table. Les
-- déclencheurs de leurs clés étrangères, posés sur parcelles_base et les deux
-- dictionnaires, partent aussi : d'où ces trois tables dans le LOCK du début.
DROP TABLE gestcons.docs_animation_agricole;
DROP TABLE gestcons.animation_contrat_agricole_acteurs;
DROP TABLE gestcons.animation_contrat_agricole_parcelles;
DROP TABLE gestcons.animation_contrat_agricole;

-- ---------------------------------------------------------------------------
-- 6. Les vues de compatibilité, pour la v3.12 en production
-- ---------------------------------------------------------------------------
-- Vues simples (une seule table dans le FROM, ni jointure ni agrégat) :
-- PostgreSQL les rend modifiables, la v3.12 y insère, modifie et supprime
-- comme dans les anciennes tables. Le filtre de domaine des vues de liens
-- passe par une sous-requête du WHERE, qui ne leur ôte pas ce caractère.
CREATE VIEW gestcons.animation_fonciere AS
SELECT id, type_action_id, date, description,
       cree_par, date_creation, modifie_par, date_modification
  FROM gestcons.animations
 WHERE domaine_animation_id <> 2;

-- domaine_animation_id est exposée pour porter le défaut Agricole : une
-- action créée par la v3.12 côté agricole va au domaine 2.
CREATE VIEW gestcons.animation_contrat_agricole AS
SELECT id, type_action_id, NULL::varchar(255) AS interlocuteur, date, description,
       cree_par, date_creation, modifie_par, date_modification,
       domaine_animation_id
  FROM gestcons.animations
 WHERE domaine_animation_id = 2;
ALTER VIEW gestcons.animation_contrat_agricole
  ALTER COLUMN domaine_animation_id SET DEFAULT 2;

CREATE VIEW gestcons.animation_fonciere_parcelles AS
SELECT animation_id, parcelle_id
  FROM gestcons.animation_parcelles
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id <> 2);

CREATE VIEW gestcons.animation_contrat_agricole_parcelles AS
SELECT animation_id, parcelle_id
  FROM gestcons.animation_parcelles
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id = 2);

CREATE VIEW gestcons.animation_fonciere_utilisateur AS
SELECT utilisateur_id, animation_id
  FROM gestcons.animation_utilisateurs
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id <> 2);

CREATE VIEW gestcons.animation_fonciere_acteurs AS
SELECT acteur_id, animation_id
  FROM gestcons.animation_acteurs
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id <> 2);

CREATE VIEW gestcons.animation_contrat_agricole_acteurs AS
SELECT acteur_id, animation_id
  FROM gestcons.animation_acteurs
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id = 2);

CREATE VIEW gestcons.docs_animation_fonciere AS
SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
  FROM gestcons.docs_animations
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id <> 2);

CREATE VIEW gestcons.docs_animation_agricole AS
SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
  FROM gestcons.docs_animations
 WHERE animation_id IN (SELECT id FROM gestcons.animations WHERE domaine_animation_id = 2);

-- Propriétaire et droits des anciennes tables. Une vue modifiable vérifie les
-- droits sur la table qu'elle lit au nom de son propriétaire, adminsig.
DO $$
DECLARE
  v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['animation_fonciere', 'animation_contrat_agricole',
                           'animation_fonciere_parcelles', 'animation_contrat_agricole_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'animation_contrat_agricole_acteurs', 'docs_animation_fonciere',
                           'docs_animation_agricole'] LOOP
    EXECUTE format('ALTER VIEW gestcons.%I OWNER TO adminsig', v);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON gestcons.%I TO claudeg, shiny', v);
    EXECUTE format('GRANT SELECT ON gestcons.%I TO shiny_lecteur', v);
    EXECUTE format('COMMENT ON VIEW gestcons.%I IS %L', v,
      'COMPATIBILITÉ, temporaire : ancien nom, lu et écrit par la v3.12 en production. '
      'Les données sont dans animations et ses tables (scripts/migration_fusion_animations.sql). '
      'À supprimer par scripts/migration_fusion_animations_nettoyage.sql une fois la production passée à la version suivante.');
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 7. Le journal d'audit : une branche « animations »
-- ---------------------------------------------------------------------------
-- Copie de la fonction en place (pg_get_functiondef au 2026-12-18), où la
-- branche animations remplace animation_fonciere et
-- animation_contrat_agricole. Propriétaire et droits ne changent pas.
-- Les deux branches remplacées, pour mémoire :
--   ELSIF TG_TABLE_NAME = 'animation_fonciere' THEN
--     ... FROM gestcons.animation_fonciere_parcelles afp
--         JOIN gestcons.parcelles_base p ON p.id = afp.parcelle_id
--         WHERE afp.animation_id = v_id AND p.site_id IS NOT NULL;
--   ELSIF TG_TABLE_NAME = 'animation_contrat_agricole' THEN
--     ... FROM gestcons.animation_contrat_agricole_parcelles acap
--         JOIN gestcons.parcelles_base p ON p.id = acap.parcelle_id
--         WHERE acap.animation_id = v_id AND p.site_id IS NOT NULL;
CREATE OR REPLACE FUNCTION gestcons.tg_audit_log()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'gestcons', 'pg_temp'
AS $function$
DECLARE
  v_row  jsonb;
  v_id   integer;
  v_site integer;
BEGIN
  IF (TG_OP = 'DELETE') THEN
    v_row := to_jsonb(OLD);
  ELSE
    v_row := to_jsonb(NEW);
  END IF;
  v_id := NULLIF(v_row ->> 'id', '')::int;

  -- 1) Rattachement DIRECT : colonne 'site_id' si présente ; sinon l'id lui-même
  -- pour la table 'sites'. to_jsonb(...)->>'clé' vaut NULL si la colonne n'existe
  -- pas (pas d'erreur) -> la même fonction marche pour toutes les tables.
  v_site := COALESCE(
    NULLIF(v_row ->> 'site_id', '')::int,
    CASE WHEN TG_TABLE_NAME = 'sites' THEN v_id END
  );
  IF v_site IS NOT NULL THEN
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    VALUES (TG_TABLE_NAME, TG_OP, v_id, v_site);
    RETURN NULL;
  END IF;

  -- 2) Rattachement INDIRECT (via parcelles) : contrats, périmètres manuels et
  -- actions. Une ligne d'audit PAR site concerné ; en pratique un seul (une
  -- parcelle n'appartient qu'à un site), le DISTINCT couvre le cas multi-sites
  -- théorique. Si rien n'est résolu (contrat sans parcelle, ou liens déjà
  -- supprimés en cascade lors d'un DELETE), aucune ligne n'est insérée.
  IF TG_TABLE_NAME = 'perimetre_parcellaire_manuel' THEN
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.parcelles p
    WHERE p.type_parcelle_id = 2 AND p.parcellaire_id = v_id AND p.site_id IS NOT NULL;

  ELSIF TG_TABLE_NAME = 'contrats_fonciers' THEN
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.contrats_foncier_parcelles cfp
    JOIN gestcons.parcelles p ON p.id = cfp.parcelle_id
    WHERE cfp.contrat_id = v_id AND p.site_id IS NOT NULL;

  ELSIF TG_TABLE_NAME = 'contrats_agricoles' THEN
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.contrats_agricoles_parcelles cap
    JOIN gestcons.parcelles p ON p.id = cap.parcelle_id
    WHERE cap.contrat_agri_id = v_id AND p.site_id IS NOT NULL;

  ELSIF TG_TABLE_NAME = 'animations' THEN
    -- Actions de tout domaine (fusion 2026-12). parcelles_base : couvre les
    -- liens vers les parcelles du site ET du périmètre élargi (fusion 2026-08).
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.animation_parcelles ap
    JOIN gestcons.parcelles_base p ON p.id = ap.parcelle_id
    WHERE ap.animation_id = v_id AND p.site_id IS NOT NULL;

  ELSE
    -- Table auditée sans rattachement résolu : journalisée quand même (site NULL).
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    VALUES (TG_TABLE_NAME, TG_OP, v_id, NULL);
  END IF;

  RETURN NULL;  -- AFTER trigger : valeur de retour ignorée
END;
$function$;

-- ---------------------------------------------------------------------------
-- 8. Analyses : les deux vues des actions (copie de scripts/analyse_role_lecture.sql)
-- ---------------------------------------------------------------------------
-- >>> début de la copie
CREATE OR REPLACE VIEW gestcons.v_analyses_animations AS
  SELECT a.id                             AS animation_id,
         a.date                           AS date_action,
         t.libelle                        AS type_action,
         sal.salaries,
         COALESCE(sal.n, 0)               AS nb_salaries,
         COALESCE(par.n, 0)               AS nb_parcelles,
         par.sites,
         COALESCE(act.n_proprietaires, 0) AS nb_proprietaires_contactes,
         COALESCE(act.n_agriculteurs, 0)  AS nb_agriculteurs_contactes,
         COALESCE(doc.n, 0)               AS nb_documents,
         dom.libelle                      AS domaine
  FROM gestcons.animations a
  LEFT JOIN gestcons.dico_type_action_animation t ON t.id = a.type_action_id
  LEFT JOIN gestcons.dico_domaine_animation dom ON dom.id = a.domaine_animation_id
  LEFT JOIN LATERAL (
    SELECT string_agg(btrim(COALESCE(u.prenom, '') || ' ' || COALESCE(u.nom, '')), ', '
                      ORDER BY u.nom, u.prenom) AS salaries,
           count(*)::int                        AS n
      FROM gestcons.animation_utilisateurs au
      JOIN gestcons.dico_utilisateur u ON u.id = au.utilisateur_id
     WHERE au.animation_id = a.id
  ) sal ON TRUE
  -- Les parcelles comptées sont celles que v_analyses_animations_parcelles
  -- rend, actives et dans le périmètre : les deux vues doivent tomber juste
  -- l'une sur l'autre.
  LEFT JOIN LATERAL (
    SELECT count(*)::int                                         AS n,
           string_agg(DISTINCT pe.nom_site, ', ' ORDER BY pe.nom_site) AS sites
      FROM gestcons.animation_parcelles ap
      JOIN gestcons.parcelles_base pb ON pb.id = ap.parcelle_id AND pb.actif
      JOIN gestcons.v_analyses_perimetre pe ON pe.id = pb.site_id
     WHERE ap.animation_id = a.id
  ) par ON TRUE
  -- dico_type_acteur : 1 = agriculteur, 2 = propriétaire.
  LEFT JOIN LATERAL (
    SELECT count(*) FILTER (WHERE ac.type_acteur_id = 2)::int AS n_proprietaires,
           count(*) FILTER (WHERE ac.type_acteur_id = 1)::int AS n_agriculteurs
      FROM gestcons.animation_acteurs aa
      JOIN gestcons.dico_acteurs_fonciers_agricoles ac ON ac.id = aa.acteur_id
     WHERE aa.animation_id = a.id
  ) act ON TRUE
  LEFT JOIN LATERAL (
    SELECT count(*)::int AS n
      FROM gestcons.docs_animations d
     WHERE d.animation_id = a.id
  ) doc ON TRUE;

COMMENT ON VIEW gestcons.v_analyses_animations IS
  'Onglet Analyses : une ligne par action menée par des salariés du CEN — appel, courriel, rencontre, réunion, visite de terrain… —, dans l''un des cinq domaines de la colonne domaine (Foncière, Agricole, Partenariat, Veille-surveillance site, Travaux de restauration), souvent auprès de propriétaires ou d''exploitants. Les personnes contactées ne sont jamais nommées, seulement comptées, et le contenu des échanges n''est pas accessible. Les parcelles visées, une par ligne, sont dans v_analyses_animations_parcelles.';

COMMENT ON COLUMN gestcons.v_analyses_animations.date_action                IS 'date de l''action';
COMMENT ON COLUMN gestcons.v_analyses_animations.type_action                IS 'Appel téléphonique, Envoi d''email, Rencontre individuelle, Réunion, Visite de terrain, Atelier…';
COMMENT ON COLUMN gestcons.v_analyses_animations.salaries                   IS 'salariés du CEN qui ont mené l''action, prénom et nom, séparés par des virgules — pour compter PAR salarié, dépaqueter avec unnest(string_to_array(salaries, '', ''))';
COMMENT ON COLUMN gestcons.v_analyses_animations.nb_parcelles               IS 'parcelles visées ; 0 pour une action qui n''en vise aucune en particulier (réunion, atelier…)';
COMMENT ON COLUMN gestcons.v_analyses_animations.sites                      IS 'sites ou secteurs dont relèvent les parcelles visées, séparés par des virgules ; vide si l''action ne vise aucune parcelle';
COMMENT ON COLUMN gestcons.v_analyses_animations.nb_proprietaires_contactes IS 'propriétaires contactés lors de l''action — leur identité n''est pas accessible';
COMMENT ON COLUMN gestcons.v_analyses_animations.nb_agriculteurs_contactes  IS 'exploitants agricoles contactés lors de l''action — leur identité n''est pas accessible';
COMMENT ON COLUMN gestcons.v_analyses_animations.nb_documents               IS 'pièces jointes à l''action (compte-rendu, courrier, convention…) — leur contenu n''est pas accessible';
COMMENT ON COLUMN gestcons.v_analyses_animations.domaine                    IS 'domaine de l''action : Foncière, Agricole, Partenariat, Veille-surveillance site ou Travaux de restauration';

CREATE OR REPLACE VIEW gestcons.v_analyses_animations_parcelles AS
  SELECT a.id                AS animation_id,
         a.date              AS date_action,
         t.libelle           AS type_action,
         pb.id               AS parcelle_id,
         c.idpar             AS reference_cadastrale,
         pe.id               AS site_id,
         pe.nom_site,
         pe.type_site,
         -- Même règle que v_analyses_parcelles : `perimetre` n'a pas le même
         -- sens selon le type, on ne le lit qu'à travers lui.
         CASE WHEN pe.type_site = 'secteur' THEN 'secteur'
              WHEN pb.perimetre             THEN 'continuité'
              ELSE 'site' END AS nature,
         dom.libelle         AS domaine
  FROM gestcons.animation_parcelles ap
  JOIN gestcons.animations a ON a.id = ap.animation_id
  LEFT JOIN gestcons.dico_type_action_animation t ON t.id = a.type_action_id
  LEFT JOIN gestcons.dico_domaine_animation dom ON dom.id = a.domaine_animation_id
  JOIN gestcons.parcelles_base pb ON pb.id = ap.parcelle_id AND pb.actif
  JOIN gestcons.v_analyses_perimetre pe ON pe.id = pb.site_id
  LEFT JOIN gestcons.dico_cadastre c ON pb.type_parcelle_id = 1 AND c.id = pb.parcellaire_id;

COMMENT ON VIEW gestcons.v_analyses_animations_parcelles IS
  'Onglet Analyses : une ligne par couple action - parcelle visée, tous domaines (colonne domaine). Une action y figure autant de fois qu''elle vise de parcelles : compter les animation_id DISTINCTS pour compter des actions. Pour la commune, la surface ou la priorité d''une parcelle, joindre v_analyses_parcelles sur parcelle_id ; une parcelle de v_analyses_parcelles absente d''ici n''a jamais été visée par une action.';

COMMENT ON COLUMN gestcons.v_analyses_animations_parcelles.nature  IS '« site » (parcelle maîtrisée, sous contrat), « continuité » (rattachée à un site, sans contrat) ou « secteur » (parcelle d''un secteur d''intervention prioritaire)';
COMMENT ON COLUMN gestcons.v_analyses_animations_parcelles.domaine IS 'domaine de l''action : Foncière, Agricole, Partenariat, Veille-surveillance site ou Travaux de restauration';
-- <<< fin de la copie

-- ---------------------------------------------------------------------------
-- 9. Contrôle
-- ---------------------------------------------------------------------------
-- Au 2026-12-18, attendu : 143 actions (130 Foncière, 13 Agricole), 902 liens
-- aux parcelles, 128 aux utilisateurs, 65 aux acteurs, 30 documents.
DO $$
DECLARE
  c record;
BEGIN
  SELECT * INTO c FROM fusion_comptes;
  IF (SELECT count(*) FROM gestcons.animations)             <> c.actions_f + c.actions_a
  OR (SELECT count(*) FROM gestcons.animations WHERE domaine_animation_id = 2) <> c.actions_a
  OR (SELECT count(*) FROM gestcons.animation_parcelles)    <> c.parcelles_f + c.parcelles_a
  OR (SELECT count(*) FROM gestcons.animation_utilisateurs) <> c.utilisateurs
  OR (SELECT count(*) FROM gestcons.animation_acteurs)      <> c.acteurs_f + c.acteurs_a
  OR (SELECT count(*) FROM gestcons.docs_animations)        <> c.docs_f + c.docs_a THEN
    RAISE EXCEPTION 'les comptes ne tombent pas juste après la fusion : rien n''est fait';
  END IF;
END $$;

SELECT d.id, d.libelle AS domaine, count(a.id) AS actions
  FROM gestcons.dico_domaine_animation d
  LEFT JOIN gestcons.animations a ON a.domaine_animation_id = d.id
 GROUP BY d.id, d.libelle
 ORDER BY d.id;

SELECT (SELECT count(*) FROM gestcons.animations)             AS actions,
       (SELECT count(*) FROM gestcons.animation_parcelles)    AS liens_parcelles,
       (SELECT count(*) FROM gestcons.animation_utilisateurs) AS liens_utilisateurs,
       (SELECT count(*) FROM gestcons.animation_acteurs)      AS liens_acteurs,
       (SELECT count(*) FROM gestcons.docs_animations)        AS documents;

\echo ''
\echo '--- actions et documents agricoles renumérotés (aucun attendu)'
SELECT 'action' AS quoi, ancien_id, nouvel_id FROM fusion_actions WHERE ancien_id <> nouvel_id
UNION ALL
SELECT 'document', ancien_id, nouvel_id FROM fusion_docs WHERE ancien_id <> nouvel_id
ORDER BY 1, 2;

COMMIT;
