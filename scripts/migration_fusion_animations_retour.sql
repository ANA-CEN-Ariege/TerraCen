-- =============================================================================
-- Retour arrière de la fusion des actions
-- (défait scripts/migration_fusion_animations.sql)
-- =============================================================================
-- Remet la base comme avant la fusion : les neuf anciennes tables avec leurs
-- noms, colonnes, contraintes, séquences, droits, commentaires et déclencheur
-- d'audit, la fonction tg_audit_log() et les deux vues d'Analyses. Leurs
-- définitions sont recopiées telles quelles d'un pg_dump --schema-only pris le
-- 2026-12-19, avant la migration.
--
-- CE QUI A ÉTÉ ÉCRIT DEPUIS LA FUSION EST GARDÉ. Chaque action retourne dans la
-- famille de son domaine du moment, avec ses liens et ses documents :
--   - domaine Agricole : animation_contrat_agricole et ses tables ;
--   - tout autre domaine : animation_fonciere et ses tables.
-- Deux choses n'ont pas de place dans l'ancien schéma, et sont perdues :
--   - le domaine des actions Partenariat, Veille-surveillance site et Travaux
--     de restauration : elles redeviennent des actions foncières, comme la
--     v3.12 les montre déjà ;
--   - les utilisateurs CEN liés à une action agricole : la famille agricole
--     n'a pas de table pour eux, ces liens sont supprimés.
-- La préparation (étape 1 ci-dessous) les liste à l'avance, ce script les
-- affiche encore avant de toucher aux données, et la sauvegarde de l'étape 3
-- les garde.
--
-- Ne bougent pas :
--   - les numéros des actions et des documents ;
--   - les FICHIERS : chaque document garde son url, et la v3.12 trouve le
--     fichier par elle, dans animation_A_<n°> comme dans animation_F_<n°> ;
--   - le journal d'audit : ses lignes écrites sous « animations » restent, et
--     le tableau de bord les compte toujours ; le retour n'y écrit rien.
-- NUMÉROTATION. Chaque famille reprend sa propre séquence : les foncières
-- après le dernier numéro donné pendant la fusion, les agricoles après leur
-- dernier numéro d'avant la fusion (noté par la migration), ou après le plus
-- grand numéro agricole revenu. Un numéro donné à une action agricole avant la
-- fusion n'est donc jamais redonné. Un même numéro peut exister dans les deux
-- familles, comme avant la fusion (la v3.12 les distingue) ; une nouvelle
-- fusion renumérote alors l'action agricole, ce que la migration prévoit.
--
-- MARCHE À SUIVRE, dans cet ordre. Les étapes 1 et 2 ne coupent rien et
-- peuvent précéder le retour de plusieurs jours.
--   1. Préparation : scripts/migration_fusion_animations_retour_preparation.sql.
--      Elle recrée les vues de compatibilité si le nettoyage les a retirées,
--      pour que la v3.12 tourne sur la base fusionnée, et liste ce que le
--      retour perdrait. Rien n'est perdu à ce stade.
--   2. Code : remettre la v3.12 partout où tourne le code fusionné.
--      - Sur main (Mac, /Users/claude/Developpements/TerraCen), sans réécrire
--        l'historique, puisque le test fait git pull --ff-only :
--          git log --oneline --reverse 41be99a..HEAD -- scripts/check_orphan_files.R \
--            scripts/check_pj_fichiers.R scripts/delete_pj_reference_cassee.R \
--            scripts/check_missing_docs.R      # à noter : voir le cherry-pick
--          git checkout v3.12 -- R app.R EFFETS-DES-ACTIONS.md scripts/delete_site.sql \
--            scripts/analyse_role_lecture.sql scripts/check_missing_docs.R \
--            scripts/check_orphan_files.R scripts/check_pj_fichiers.R \
--            scripts/delete_pj_reference_cassee.R
--          git diff v3.12 --stat -- R app.R          # doit être vide
--          git commit -m "Retour au code v3.12 (fusion des actions annulée)" && git push
--          git cherry-pick 8c8259d abf8316 && git push
--        Ce qui a changé depuis la v3.12 dans ces fichiers repart avec : le
--        reporter ensuite, s'il faut le garder. Les scripts de maintenance en
--        font partie : ceux de la fusion, face aux anciennes tables, prendraient
--        toutes les pièces jointes d'actions pour des orphelines. Leurs
--        correctifs de sûreté, eux, n'ont rien à voir avec la fusion : le
--        cherry-pick les reporte aussitôt, avant le déploiement. Au 2026-12-19,
--        ce sont 8c8259d (check_orphan_files.R s'arrête si une requête échoue)
--        et abf8316 (une pièce jointe n'est cassée que si son fichier manque
--        dans les Docs des deux instances), qui s'appliquent proprement sur la
--        v3.12 (essayé). Si le git log du début en montre d'autres, les ajouter
--        au cherry-pick, du plus ancien au plus récent, sauf ceux qui
--        supposent les nouvelles tables.
--      - Test (serveur 10.0.1.6) :
--          sudo -u shiny -H bash -c '/srv/shiny-server/TerraCEN-Test/deploy.sh'
--      - Production, si elle a reçu une version avec la fusion : un tag publié
--        ne se déplace pas ; il faut une nouvelle version (release) faite de
--        main ainsi revenu, puis deploy.sh sans argument. En attendant (serveur
--        10.0.1.6) :
--          sudo -u shiny -H bash -c '/srv/shiny-server/TerraCEN/deploy.sh v3.12'
--        Le deploy.sh suivant sans argument reprendrait le plus haut tag.
--      Plus aucune instance ne doit faire tourner le code fusionné : il cesse
--      de fonctionner au retour.
--   3. Sauvegarde de l'état fusionné (commande ci-dessous).
--   4. Ce script, à une heure creuse.
--
-- VERROUS. Le temps de la transaction (4,9 s à l'essai du 2026-12-19,
-- lancée depuis le Mac, presque tout en allers-retours réseau) : les tables
-- d'actions, le dictionnaire des domaines et les vues supprimées puis
-- recréées sont inaccessibles ; les écritures de parcelles_base,
-- dico_type_action_animation et dico_acteurs_fonciers_agricoles attendent.
-- La page d'accueil lisant les actions, toute l'application, production
-- comprise, peut attendre jusqu'au COMMIT : d'où l'heure creuse. Chaque
-- attente de verrou est bornée à 5 s. Si une écriture en cours dans
-- l'application s'interbloque avec le retour, c'est en principe lui que
-- PostgreSQL arrête, en 0,1 s. Si la connexion tombe, le serveur abandonne la
-- transaction après 15 s d'inactivité. Dans tous ces cas, rien n'est fait :
-- il suffit de relancer.
--
-- Pas rejouable : un second passage s'arrête sur « animations n'est pas une
-- table », sans rien toucher. Le script s'arrête aussi, avant tout verrou, si
-- l'état fusionné n'est plus celui que la migration a laissé (colonnes, clés
-- étrangères, déclencheurs, fonction d'audit, vues d'Analyses) : il perdrait
-- ce changement sans bruit. Tout se fait en une transaction : une erreur n'a
-- aucun effet.
--
-- Étapes 3 et 4, depuis le Mac, dans /Users/claude/Developpements/TerraCen :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   # 3. sauvegarde de l'état fusionné, dans scripts/local/ (non versionné)
--   PGPASSWORD="$DB_PASSWORD" pg_dump -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -Fc -t 'gestcons.animation*' -t 'gestcons.docs_animation*' -t 'gestcons.dico_domaine_animation' \
--     -t 'gestcons.v_analyses_animations*' -f scripts/local/sauvegarde_actions_avant_retour.dump
--   # 4. le retour ; sa sortie est gardée dans scripts/local/
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_fusion_animations_retour.sql 2>&1 \
--     | tee scripts/local/retour_fusion_actions.log
-- =============================================================================

-- Rien ne doit attendre une touche pendant que la transaction tient ses verrous.
\pset pager off

BEGIN;

-- Si une session tient l'un des objets, échouer vite plutôt que de bloquer
-- l'application derrière soi.
SET LOCAL lock_timeout = '5s';
-- Si la connexion tombe, ne pas garder les verrous : entre deux instructions,
-- le serveur n'attend normalement qu'un aller-retour réseau.
SET LOCAL idle_in_transaction_session_timeout = '15s';
-- En cas d'interblocage avec une écriture de l'application, que ce soit le
-- retour qui renonce : il le détecte au bout de 0,1 s, l'application au bout
-- de 1 s. Rien n'est fait, on le relance ; l'utilisateur ne voit pas d'erreur.
SET LOCAL deadlock_timeout = '100ms';

-- ---------------------------------------------------------------------------
-- 0. Préalables
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  t text;
  autres text;
BEGIN
  FOREACH t IN ARRAY ARRAY['animations', 'animation_parcelles', 'animation_utilisateurs',
                           'animation_acteurs', 'docs_animations', 'dico_domaine_animation'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_class
                    WHERE relnamespace = 'gestcons'::regnamespace
                      AND relname = t AND relkind = 'r') THEN
      RAISE EXCEPTION 'gestcons.% n''est pas une table : la fusion n''a pas été passée, ou ce retour l''a déjà défaite', t;
    END IF;
  END LOOP;
  -- Les anciens noms ne portent plus, au plus, que les vues de compatibilité.
  FOREACH t IN ARRAY ARRAY['animation_fonciere', 'animation_fonciere_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'docs_animation_fonciere', 'animation_contrat_agricole',
                           'animation_contrat_agricole_parcelles',
                           'animation_contrat_agricole_acteurs', 'docs_animation_agricole',
                           'animation_fonciere_id_seq', 'docs_animation_fonciere_id_seq',
                           'animation_contrat_agricole_id_seq', 'docs_animation_agricole_id_seq'] LOOP
    IF EXISTS (SELECT 1 FROM pg_class
                WHERE relnamespace = 'gestcons'::regnamespace
                  AND relname = t AND relkind <> 'v') THEN
      RAISE EXCEPTION 'gestcons.% existe et n''est pas une vue de compatibilité : état inattendu', t;
    END IF;
  END LOOP;
  -- Un objet bâti depuis sur les nouvelles tables (une vue de MapCen…) ne
  -- survivrait pas au retour : le signaler plutôt que de le casser.
  SELECT string_agg(DISTINCT v.oid::regclass::text, ', ') INTO autres
    FROM pg_depend d
    JOIN pg_rewrite rw ON rw.oid = d.objid AND d.classid = 'pg_rewrite'::regclass
    JOIN pg_class v ON v.oid = rw.ev_class
   WHERE d.refobjid IN ('gestcons.animations'::regclass, 'gestcons.animation_parcelles'::regclass,
                        'gestcons.animation_utilisateurs'::regclass, 'gestcons.animation_acteurs'::regclass,
                        'gestcons.docs_animations'::regclass, 'gestcons.dico_domaine_animation'::regclass)
     AND v.oid NOT IN (SELECT oid FROM pg_class
                        WHERE relnamespace = 'gestcons'::regnamespace
                          AND relname IN ('animation_fonciere', 'animation_fonciere_parcelles',
                                          'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                                          'docs_animation_fonciere', 'animation_contrat_agricole',
                                          'animation_contrat_agricole_parcelles',
                                          'animation_contrat_agricole_acteurs', 'docs_animation_agricole',
                                          'v_analyses_animations', 'v_analyses_animations_parcelles'));
  IF autres IS NOT NULL THEN
    RAISE EXCEPTION 'des vues lisent les nouvelles tables (%) : les adapter avant le retour', autres;
  END IF;
END $$;

-- L'état fusionné doit être celui que la migration a laissé, pour lequel ce
-- retour est écrit (relevé sur une copie de la base le 2026-12-19). Sinon il
-- perdrait sans bruit une colonne, une clé étrangère ou un déclencheur ajoutés
-- depuis, ou un changement de la fonction d'audit ou des vues d'Analyses,
-- qu'il remplace par leur version d'avant la fusion.
DO $$
DECLARE
  ecarts text;
  chemin text := current_setting('search_path');
BEGIN
  WITH attendu (tbl, col, typ) AS (VALUES
    ('animation_acteurs', 'acteur_id', 'integer'),
    ('animation_acteurs', 'animation_id', 'integer'),
    ('animation_parcelles', 'animation_id', 'integer'),
    ('animation_parcelles', 'parcelle_id', 'integer'),
    ('animation_utilisateurs', 'utilisateur_id', 'integer'),
    ('animation_utilisateurs', 'animation_id', 'integer'),
    ('animations', 'id', 'integer'),
    ('animations', 'type_action_id', 'integer'),
    ('animations', 'date', 'date'),
    ('animations', 'description', 'text'),
    ('animations', 'cree_par', 'character varying(50)'),
    ('animations', 'date_creation', 'timestamp without time zone'),
    ('animations', 'modifie_par', 'character varying(50)'),
    ('animations', 'date_modification', 'timestamp without time zone'),
    ('animations', 'domaine_animation_id', 'integer'),
    ('dico_domaine_animation', 'id', 'integer'),
    ('dico_domaine_animation', 'libelle', 'character varying(255)'),
    ('docs_animations', 'id', 'integer'),
    ('docs_animations', 'animation_id', 'integer'),
    ('docs_animations', 'nom_fichier', 'character varying(255)'),
    ('docs_animations', 'url', 'character varying(255)'),
    ('docs_animations', 'type_document', 'character varying(100)'),
    ('docs_animations', 'date_creation', 'date'),
    ('docs_animations', 'remarque', 'text')
  ), present (tbl, col, typ) AS (
    SELECT c.relname::text, a.attname::text, format_type(a.atttypid, a.atttypmod)
      FROM pg_attribute a
      JOIN pg_class c ON c.oid = a.attrelid
     WHERE c.relnamespace = 'gestcons'::regnamespace
       AND c.relname IN ('animations', 'animation_parcelles', 'animation_utilisateurs',
                         'animation_acteurs', 'docs_animations', 'dico_domaine_animation')
       AND a.attnum > 0 AND NOT a.attisdropped
  )
  SELECT string_agg(ecart, ', ' ORDER BY ecart) INTO ecarts FROM (
    SELECT format('%s.%s %s en plus', tbl, col, typ) AS ecart
      FROM (SELECT * FROM present EXCEPT SELECT * FROM attendu) x
    UNION ALL
    SELECT format('%s.%s %s manquante', tbl, col, typ)
      FROM (SELECT * FROM attendu EXCEPT SELECT * FROM present) y) z;
  IF ecarts IS NOT NULL THEN
    RAISE EXCEPTION 'colonnes changées depuis la fusion (%) : adapter ce retour avant de le passer', ecarts;
  END IF;

  -- Clés étrangères qui partent de ces tables ou y mènent ; dernière colonne,
  -- l'effet d'une suppression : c pour ON DELETE CASCADE, a pour NO ACTION.
  WITH attendu (tbl, cle, vers, suppression) AS (VALUES
    ('animation_acteurs', 'animation_acteurs_acteur_id_fkey', 'gestcons.dico_acteurs_fonciers_agricoles', 'c'),
    ('animation_acteurs', 'animation_acteurs_animation_id_fkey', 'gestcons.animations', 'c'),
    ('animation_parcelles', 'animation_parcelles_animation_id_fkey', 'gestcons.animations', 'a'),
    ('animation_parcelles', 'animation_parcelles_parcelle_id_fkey', 'gestcons.parcelles_base', 'a'),
    ('animation_utilisateurs', 'animation_utilisateurs_animation_id_fkey', 'gestcons.animations', 'c'),
    ('animation_utilisateurs', 'animation_utilisateurs_utilisateur_id_fkey', 'gestcons.dico_utilisateur', 'c'),
    ('animations', 'animations_domaine_animation_id_fkey', 'gestcons.dico_domaine_animation', 'a'),
    ('animations', 'animations_type_action_id_fkey', 'gestcons.dico_type_action_animation', 'a'),
    ('docs_animations', 'docs_animations_animation_id_fkey', 'gestcons.animations', 'c')
  ), present (tbl, cle, vers, suppression) AS (
    SELECT CASE WHEN cl.relnamespace = 'gestcons'::regnamespace THEN cl.relname::text
                ELSE cl.relnamespace::regnamespace::text || '.' || cl.relname END,
           co.conname::text,
           cf.relnamespace::regnamespace::text || '.' || cf.relname,
           co.confdeltype::text
      FROM pg_constraint co
      JOIN pg_class cl ON cl.oid = co.conrelid
      JOIN pg_class cf ON cf.oid = co.confrelid
     WHERE co.contype = 'f'
       AND (co.conrelid IN (SELECT oid FROM pg_class
                             WHERE relnamespace = 'gestcons'::regnamespace
                               AND relname IN ('animations', 'animation_parcelles', 'animation_utilisateurs',
                         'animation_acteurs', 'docs_animations', 'dico_domaine_animation'))
         OR co.confrelid IN (SELECT oid FROM pg_class
                              WHERE relnamespace = 'gestcons'::regnamespace
                                AND relname IN ('animations', 'animation_parcelles', 'animation_utilisateurs',
                         'animation_acteurs', 'docs_animations', 'dico_domaine_animation')))
  )
  SELECT string_agg(ecart, ', ' ORDER BY ecart) INTO ecarts FROM (
    SELECT format('%s sur %s en plus', cle, tbl) AS ecart
      FROM (SELECT * FROM present EXCEPT SELECT * FROM attendu) x
    UNION ALL
    SELECT format('%s sur %s manquante', cle, tbl)
      FROM (SELECT * FROM attendu EXCEPT SELECT * FROM present) y) z;
  IF ecarts IS NOT NULL THEN
    RAISE EXCEPTION 'clés étrangères changées depuis la fusion (%) : adapter ce retour avant de le passer', ecarts;
  END IF;

  SELECT string_agg(format('%s sur %s', t.tgname, c.relname), ', ' ORDER BY 1) INTO ecarts
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
   WHERE NOT t.tgisinternal
     AND c.relnamespace = 'gestcons'::regnamespace
     AND c.relname IN ('animations', 'animation_parcelles', 'animation_utilisateurs',
                         'animation_acteurs', 'docs_animations', 'dico_domaine_animation')
     AND (c.relname::text, t.tgname::text) <> ('animations', 'trg_audit');
  IF ecarts IS NOT NULL THEN
    RAISE EXCEPTION 'déclencheurs ajoutés depuis la fusion (%) : adapter ce retour avant de le passer', ecarts;
  END IF;

  IF md5(pg_get_functiondef('gestcons.tg_audit_log()'::regprocedure))
     <> 'a81d1eaa40f2b4642cccc57be774db6a' THEN
    RAISE EXCEPTION 'gestcons.tg_audit_log() a changé depuis la fusion : ce retour la remplacerait par sa version d''avant ; reporter le changement dans sa section 7';
  END IF;

  -- Empreintes calculées avec le chemin de recherche par défaut : un nom de la
  -- définition n'est préfixé de son schéma que s'il n'est pas dans le chemin.
  PERFORM set_config('search_path', '"$user", public', true);
  IF (to_regclass('gestcons.v_analyses_animations') IS NOT NULL
      AND md5(pg_get_viewdef('gestcons.v_analyses_animations'::regclass))
          <> '4fc7eede91e6c460a445d038632b303d')
  OR (to_regclass('gestcons.v_analyses_animations_parcelles') IS NOT NULL
      AND md5(pg_get_viewdef('gestcons.v_analyses_animations_parcelles'::regclass))
          <> 'f670b8252fc8847fc3a84de6e5f32148') THEN
    RAISE EXCEPTION 'les vues d''Analyses des actions ont changé depuis la fusion : ce retour les remplacerait par leur version d''avant ; reporter le changement dans sa section 8';
  END IF;
  PERFORM set_config('search_path', chemin, true);
END $$;

-- ---------------------------------------------------------------------------
-- 1. Les vues tombent d'abord, puis les verrous
-- ---------------------------------------------------------------------------
-- Une requête en cours sur une vue tient un verrou partagé sur elle ET sur
-- les tables qu'elle lit : la supprimer avant de verrouiller ces tables évite
-- d'attendre une requête qui nous attendrait. Les vues de compatibilité
-- manquent si le nettoyage est déjà passé.
DO $$
DECLARE
  v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['animation_fonciere', 'animation_contrat_agricole',
                           'animation_fonciere_parcelles', 'animation_contrat_agricole_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'animation_contrat_agricole_acteurs', 'docs_animation_fonciere',
                           'docs_animation_agricole'] LOOP
    IF EXISTS (SELECT 1 FROM pg_class
                WHERE relnamespace = 'gestcons'::regnamespace
                  AND relname = v AND relkind = 'v') THEN
      EXECUTE format('DROP VIEW gestcons.%I', v);
    END IF;
  END LOOP;
END $$;

-- Recréées en section 8 sur les anciennes tables : elles lisent la colonne de
-- domaine et son dictionnaire, qui disparaissent.
DROP VIEW IF EXISTS gestcons.v_analyses_animations;
DROP VIEW IF EXISTS gestcons.v_analyses_animations_parcelles;

-- Tables référencées par les clés étrangères agricoles recréées : SHARE ROW
-- EXCLUSIVE suffit à poser ces clés, et laisse lire.
LOCK TABLE gestcons.parcelles_base,
           gestcons.dico_type_action_animation,
           gestcons.dico_acteurs_fonciers_agricoles
  IN SHARE ROW EXCLUSIVE MODE;

LOCK TABLE gestcons.animations,
           gestcons.animation_parcelles,
           gestcons.animation_utilisateurs,
           gestcons.animation_acteurs,
           gestcons.docs_animations,
           gestcons.dico_domaine_animation
  IN ACCESS EXCLUSIVE MODE;

-- ---------------------------------------------------------------------------
-- 2. Ce que l'ancien schéma ne sait pas porter
-- ---------------------------------------------------------------------------
\echo ''
\echo '--- actions d''un domaine sans équivalent : elles redeviennent foncières'
SELECT a.id, d.libelle AS domaine, a.date, t.libelle AS type_action
  FROM gestcons.animations a
  JOIN gestcons.dico_domaine_animation d ON d.id = a.domaine_animation_id
  LEFT JOIN gestcons.dico_type_action_animation t ON t.id = a.type_action_id
 WHERE a.domaine_animation_id NOT IN (1, 2)
 ORDER BY a.id;

\echo '--- utilisateurs CEN liés à une action agricole : ces liens sont supprimés'
SELECT au.animation_id, au.utilisateur_id,
       btrim(COALESCE(u.prenom, '') || ' ' || COALESCE(u.nom, '')) AS utilisateur
  FROM gestcons.animation_utilisateurs au
  JOIN gestcons.animations a ON a.id = au.animation_id AND a.domaine_animation_id = 2
  LEFT JOIN gestcons.dico_utilisateur u ON u.id = au.utilisateur_id
 ORDER BY 1, 2;

-- Les lignes qui retournent côté agricole, et les comptes d'avant, pour les
-- contrôles.
CREATE TEMP TABLE retour_actions ON COMMIT DROP AS
SELECT id, type_action_id, date, description,
       cree_par, date_creation, modifie_par, date_modification
  FROM gestcons.animations
 WHERE domaine_animation_id = 2;

CREATE TEMP TABLE retour_parcelles ON COMMIT DROP AS
SELECT animation_id, parcelle_id
  FROM gestcons.animation_parcelles
 WHERE animation_id IN (SELECT id FROM retour_actions);

CREATE TEMP TABLE retour_acteurs ON COMMIT DROP AS
SELECT acteur_id, animation_id
  FROM gestcons.animation_acteurs
 WHERE animation_id IN (SELECT id FROM retour_actions);

CREATE TEMP TABLE retour_docs ON COMMIT DROP AS
SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
  FROM gestcons.docs_animations
 WHERE animation_id IN (SELECT id FROM retour_actions);

CREATE TEMP TABLE retour_comptes ON COMMIT DROP AS
SELECT (SELECT count(*) FROM gestcons.animations)             AS actions,
       (SELECT count(*) FROM retour_actions)                  AS actions_a,
       (SELECT count(*) FROM gestcons.animation_parcelles)    AS parcelles,
       (SELECT count(*) FROM gestcons.animation_utilisateurs) AS utilisateurs,
       (SELECT count(*) FROM gestcons.animation_utilisateurs
         WHERE animation_id IN (SELECT id FROM retour_actions)) AS utilisateurs_a,
       (SELECT count(*) FROM gestcons.animation_acteurs)      AS acteurs,
       (SELECT count(*) FROM gestcons.docs_animations)        AS docs;

-- ---------------------------------------------------------------------------
-- 3. Les quatre tables agricoles, telles qu'avant la fusion
-- ---------------------------------------------------------------------------
-- Copie du pg_dump : le propriétaire avant les droits, comme pg_restore,
-- sans quoi les droits n'auraient pas le même concédant. Le déclencheur
-- d'audit est posé en section 9, après la recopie, qui ne s'écrit donc pas
-- au journal.
CREATE TABLE gestcons.animation_contrat_agricole (
    id integer NOT NULL,
    type_action_id integer NOT NULL,
    interlocuteur character varying(255),
    date timestamp without time zone NOT NULL,
    description text,
    cree_par character varying(50) NOT NULL,
    date_creation timestamp without time zone DEFAULT now() NOT NULL,
    modifie_par character varying(50) NOT NULL,
    date_modification timestamp without time zone DEFAULT now() NOT NULL
);


ALTER TABLE gestcons.animation_contrat_agricole OWNER TO adminsig;

COMMENT ON TABLE gestcons.animation_contrat_agricole IS 'Suivi des actions dans le cadre de l’animation de contrats agricoles, avec ou sans contrat associé';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.id IS 'Identifiant unique de l''action d''animation';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.type_action_id IS 'Type d’action foncière';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.interlocuteur IS 'Nom de l''interlocuteur (propriétaire, exploitant, etc.)';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.date IS 'Date à laquelle l’action a été réalisée';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.description IS 'Compte-rendu ou résumé de l’action entreprise';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.cree_par IS 'Utilisateur ayant enregistré l’action';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.date_creation IS 'Date de création de l’enregistrement';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.modifie_par IS 'Utilisateur ayant modifié l’action';

COMMENT ON COLUMN gestcons.animation_contrat_agricole.date_modification IS 'Date de dernière modification';

CREATE TABLE gestcons.animation_contrat_agricole_acteurs (
    acteur_id integer NOT NULL,
    animation_id integer NOT NULL
);


ALTER TABLE gestcons.animation_contrat_agricole_acteurs OWNER TO adminsig;

CREATE SEQUENCE gestcons.animation_contrat_agricole_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE gestcons.animation_contrat_agricole_id_seq OWNER TO adminsig;

ALTER SEQUENCE gestcons.animation_contrat_agricole_id_seq OWNED BY gestcons.animation_contrat_agricole.id;

CREATE TABLE gestcons.animation_contrat_agricole_parcelles (
    animation_id integer NOT NULL,
    parcelle_id integer NOT NULL
);


ALTER TABLE gestcons.animation_contrat_agricole_parcelles OWNER TO adminsig;

COMMENT ON TABLE gestcons.animation_contrat_agricole_parcelles IS 'Table de liaison entre les actions sur les contrats agricoles et les parcelles concernées';

COMMENT ON COLUMN gestcons.animation_contrat_agricole_parcelles.animation_id IS 'Identifiant de l’action concernant un contrat agricole';

COMMENT ON COLUMN gestcons.animation_contrat_agricole_parcelles.parcelle_id IS 'Parcelle concernée par l’action';

CREATE TABLE gestcons.docs_animation_agricole (
    id integer NOT NULL,
    animation_id integer NOT NULL,
    nom_fichier character varying(255),
    url character varying(255) NOT NULL,
    type_document character varying(100),
    date_creation date DEFAULT CURRENT_DATE,
    remarque text
);


ALTER TABLE gestcons.docs_animation_agricole OWNER TO adminsig;

CREATE SEQUENCE gestcons.docs_animation_agricole_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE gestcons.docs_animation_agricole_id_seq OWNER TO adminsig;

ALTER SEQUENCE gestcons.docs_animation_agricole_id_seq OWNED BY gestcons.docs_animation_agricole.id;

ALTER TABLE ONLY gestcons.animation_contrat_agricole ALTER COLUMN id SET DEFAULT nextval('gestcons.animation_contrat_agricole_id_seq'::regclass);

ALTER TABLE ONLY gestcons.docs_animation_agricole ALTER COLUMN id SET DEFAULT nextval('gestcons.docs_animation_agricole_id_seq'::regclass);

ALTER TABLE ONLY gestcons.animation_contrat_agricole
    ADD CONSTRAINT animation_contrat_agricole_pkey PRIMARY KEY (id);

ALTER TABLE ONLY gestcons.animation_contrat_agricole_acteurs
    ADD CONSTRAINT animation_contrat_agricole_acteurs_pkey PRIMARY KEY (acteur_id, animation_id);

ALTER TABLE ONLY gestcons.animation_contrat_agricole_parcelles
    ADD CONSTRAINT animation_contrat_agricole_parcelles_pkey PRIMARY KEY (animation_id, parcelle_id);

ALTER TABLE ONLY gestcons.docs_animation_agricole
    ADD CONSTRAINT docs_animation_agricole_pkey PRIMARY KEY (id);

ALTER TABLE ONLY gestcons.animation_contrat_agricole
    ADD CONSTRAINT animation_contrat_agricole_type_action_id_fkey FOREIGN KEY (type_action_id) REFERENCES gestcons.dico_type_action_animation(id);

ALTER TABLE ONLY gestcons.animation_contrat_agricole_acteurs
    ADD CONSTRAINT animation_contrat_agricole_acteurs_acteur_id_fkey FOREIGN KEY (acteur_id) REFERENCES gestcons.dico_acteurs_fonciers_agricoles(id) ON DELETE CASCADE;

ALTER TABLE ONLY gestcons.animation_contrat_agricole_acteurs
    ADD CONSTRAINT animation_contrat_agricole_acteurs_animation_id_fkey FOREIGN KEY (animation_id) REFERENCES gestcons.animation_contrat_agricole(id) ON DELETE CASCADE;

ALTER TABLE ONLY gestcons.animation_contrat_agricole_parcelles
    ADD CONSTRAINT animation_contrat_agricole_parcelles_animation_id_fkey FOREIGN KEY (animation_id) REFERENCES gestcons.animation_contrat_agricole(id);

ALTER TABLE ONLY gestcons.animation_contrat_agricole_parcelles
    ADD CONSTRAINT animation_contrat_agricole_parcelles_parcelle_id_fkey FOREIGN KEY (parcelle_id) REFERENCES gestcons.parcelles_base(id);

ALTER TABLE ONLY gestcons.docs_animation_agricole
    ADD CONSTRAINT docs_animation_agricole_animation_id_fkey FOREIGN KEY (animation_id) REFERENCES gestcons.animation_contrat_agricole(id) ON DELETE CASCADE;

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole TO claudeg;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole TO shiny;
GRANT SELECT ON TABLE gestcons.animation_contrat_agricole TO shiny_lecteur;

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole_acteurs TO claudeg;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole_acteurs TO shiny;
GRANT SELECT ON TABLE gestcons.animation_contrat_agricole_acteurs TO shiny_lecteur;

GRANT ALL ON SEQUENCE gestcons.animation_contrat_agricole_id_seq TO claudeg;
GRANT ALL ON SEQUENCE gestcons.animation_contrat_agricole_id_seq TO shiny;

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole_parcelles TO claudeg;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.animation_contrat_agricole_parcelles TO shiny;
GRANT SELECT ON TABLE gestcons.animation_contrat_agricole_parcelles TO shiny_lecteur;

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.docs_animation_agricole TO claudeg;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE gestcons.docs_animation_agricole TO shiny;
GRANT SELECT ON TABLE gestcons.docs_animation_agricole TO shiny_lecteur;

GRANT ALL ON SEQUENCE gestcons.docs_animation_agricole_id_seq TO claudeg;
GRANT ALL ON SEQUENCE gestcons.docs_animation_agricole_id_seq TO shiny;

-- ---------------------------------------------------------------------------
-- 4. Les actions agricoles y retournent
-- ---------------------------------------------------------------------------
-- Même numéro. La date reprend son type d'avant (timestamp, à minuit) ;
-- l'interlocuteur, jamais rempli, reste vide.
INSERT INTO gestcons.animation_contrat_agricole
       (id, type_action_id, interlocuteur, date, description,
        cree_par, date_creation, modifie_par, date_modification)
SELECT id, type_action_id, NULL, date::timestamp, description,
       cree_par, date_creation, modifie_par, date_modification
  FROM retour_actions
 ORDER BY id;

INSERT INTO gestcons.animation_contrat_agricole_parcelles (animation_id, parcelle_id)
SELECT animation_id, parcelle_id FROM retour_parcelles;

INSERT INTO gestcons.animation_contrat_agricole_acteurs (acteur_id, animation_id)
SELECT acteur_id, animation_id FROM retour_acteurs;

INSERT INTO gestcons.docs_animation_agricole
       (id, animation_id, nom_fichier, url, type_document, date_creation, remarque)
SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
  FROM retour_docs
 ORDER BY id;

-- Puis quittent les tables fusionnées. Les liens aux utilisateurs partent ici
-- (voir la liste de la section 2). Pas de ligne d'audit : ce n'est pas une
-- suppression d'action.
ALTER TABLE gestcons.animations DISABLE TRIGGER trg_audit;
DELETE FROM gestcons.docs_animations        WHERE animation_id IN (SELECT id FROM retour_actions);
DELETE FROM gestcons.animation_acteurs      WHERE animation_id IN (SELECT id FROM retour_actions);
DELETE FROM gestcons.animation_utilisateurs WHERE animation_id IN (SELECT id FROM retour_actions);
DELETE FROM gestcons.animation_parcelles    WHERE animation_id IN (SELECT id FROM retour_actions);
DELETE FROM gestcons.animations             WHERE id IN (SELECT id FROM retour_actions);
ALTER TABLE gestcons.animations ENABLE TRIGGER trg_audit;

-- Les séquences agricoles repartent de leur valeur au moment de la fusion,
-- que la migration a notée dans le commentaire du dictionnaire des domaines
-- (à défaut : 28 et 10, leur valeur au 2026-12-19), ou du plus grand numéro
-- agricole revenu s'il est au-delà. Le dictionnaire disparaît en section 5.
SELECT setval('gestcons.animation_contrat_agricole_id_seq',
              GREATEST(COALESCE(substring(obj_description('gestcons.dico_domaine_animation'::regclass, 'pg_class')
                                          FROM 'fusion : actions (\d+), documents \d+\.')::bigint, 28),
                       (SELECT max(id) FROM gestcons.animation_contrat_agricole)));
SELECT setval('gestcons.docs_animation_agricole_id_seq',
              GREATEST(COALESCE(substring(obj_description('gestcons.dico_domaine_animation'::regclass, 'pg_class')
                                          FROM 'fusion : actions \d+, documents (\d+)\.')::bigint, 10),
                       (SELECT max(id) FROM gestcons.docs_animation_agricole)));

-- Chaque ligne se retrouve à l'identique côté agricole, et plus côté fusionné.
DO $$
DECLARE
  n bigint;
BEGIN
  SELECT count(*) INTO n FROM (
    (SELECT id, type_action_id, date::timestamp, description,
            cree_par, date_creation, modifie_par, date_modification FROM retour_actions
     EXCEPT
     SELECT id, type_action_id, date, description,
            cree_par, date_creation, modifie_par, date_modification
       FROM gestcons.animation_contrat_agricole WHERE interlocuteur IS NULL)
    UNION ALL
    (SELECT id, type_action_id, date, description,
            cree_par, date_creation, modifie_par, date_modification
       FROM gestcons.animation_contrat_agricole
     EXCEPT
     SELECT id, type_action_id, date::timestamp, description,
            cree_par, date_creation, modifie_par, date_modification FROM retour_actions)) x;
  IF n > 0 THEN RAISE EXCEPTION '% action(s) agricole(s) mal revenue(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    (SELECT * FROM retour_parcelles
     EXCEPT SELECT animation_id, parcelle_id FROM gestcons.animation_contrat_agricole_parcelles)
    UNION ALL
    (SELECT animation_id, parcelle_id FROM gestcons.animation_contrat_agricole_parcelles
     EXCEPT SELECT * FROM retour_parcelles)) x;
  IF n > 0 THEN RAISE EXCEPTION '% lien(s) agricole(s) aux parcelles mal revenu(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    (SELECT * FROM retour_acteurs
     EXCEPT SELECT acteur_id, animation_id FROM gestcons.animation_contrat_agricole_acteurs)
    UNION ALL
    (SELECT acteur_id, animation_id FROM gestcons.animation_contrat_agricole_acteurs
     EXCEPT SELECT * FROM retour_acteurs)) x;
  IF n > 0 THEN RAISE EXCEPTION '% lien(s) agricole(s) aux acteurs mal revenu(s)', n; END IF;

  SELECT count(*) INTO n FROM (
    (SELECT * FROM retour_docs
     EXCEPT SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
              FROM gestcons.docs_animation_agricole)
    UNION ALL
    (SELECT id, animation_id, nom_fichier, url, type_document, date_creation, remarque
       FROM gestcons.docs_animation_agricole
     EXCEPT SELECT * FROM retour_docs)) x;
  IF n > 0 THEN RAISE EXCEPTION '% document(s) agricole(s) mal revenu(s)', n; END IF;

  IF EXISTS (SELECT 1 FROM gestcons.animations WHERE domaine_animation_id = 2) THEN
    RAISE EXCEPTION 'des actions agricoles restent dans animations';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 5. Le domaine disparaît
-- ---------------------------------------------------------------------------
-- La clé étrangère part avec la colonne.
ALTER TABLE gestcons.animations DROP COLUMN domaine_animation_id;
DROP TABLE gestcons.dico_domaine_animation;

-- ---------------------------------------------------------------------------
-- 6. Les tables foncières reprennent leurs noms
-- ---------------------------------------------------------------------------
ALTER TABLE gestcons.animations RENAME TO animation_fonciere;
ALTER SEQUENCE gestcons.animations_id_seq RENAME TO animation_fonciere_id_seq;
ALTER TABLE gestcons.animation_fonciere RENAME CONSTRAINT animations_pkey
  TO animation_fonciere_pkey;
ALTER TABLE gestcons.animation_fonciere RENAME CONSTRAINT animations_type_action_id_fkey
  TO animation_fonciere_type_action_id_fkey;

ALTER TABLE gestcons.animation_parcelles RENAME TO animation_fonciere_parcelles;
ALTER TABLE gestcons.animation_fonciere_parcelles RENAME CONSTRAINT animation_parcelles_pkey
  TO animation_fonciere_parcelles_pkey;
ALTER TABLE gestcons.animation_fonciere_parcelles RENAME CONSTRAINT animation_parcelles_animation_id_fkey
  TO animation_fonciere_parcelles_animation_id_fkey;
ALTER TABLE gestcons.animation_fonciere_parcelles RENAME CONSTRAINT animation_parcelles_parcelle_id_fkey
  TO animation_fonciere_parcelles_parcelle_id_fkey;

ALTER TABLE gestcons.animation_utilisateurs RENAME TO animation_fonciere_utilisateur;
ALTER TABLE gestcons.animation_fonciere_utilisateur RENAME CONSTRAINT animation_utilisateurs_pkey
  TO animation_fonciere_utilisateur_pkey;
ALTER TABLE gestcons.animation_fonciere_utilisateur RENAME CONSTRAINT animation_utilisateurs_animation_id_fkey
  TO animation_fonciere_utilisateur_animation_id_fkey;
ALTER TABLE gestcons.animation_fonciere_utilisateur RENAME CONSTRAINT animation_utilisateurs_utilisateur_id_fkey
  TO animation_fonciere_utilisateur_utilisateur_id_fkey;

ALTER TABLE gestcons.animation_acteurs RENAME TO animation_fonciere_acteurs;
ALTER TABLE gestcons.animation_fonciere_acteurs RENAME CONSTRAINT animation_acteurs_pkey
  TO animation_fonciere_acteurs_pkey;
ALTER TABLE gestcons.animation_fonciere_acteurs RENAME CONSTRAINT animation_acteurs_acteur_id_fkey
  TO animation_fonciere_acteurs_acteur_id_fkey;
ALTER TABLE gestcons.animation_fonciere_acteurs RENAME CONSTRAINT animation_acteurs_animation_id_fkey
  TO animation_fonciere_acteurs_animation_id_fkey;

ALTER TABLE gestcons.docs_animations RENAME TO docs_animation_fonciere;
ALTER SEQUENCE gestcons.docs_animations_id_seq RENAME TO docs_animation_fonciere_id_seq;
ALTER TABLE gestcons.docs_animation_fonciere RENAME CONSTRAINT docs_animations_pkey
  TO docs_animation_fonciere_pkey;
ALTER TABLE gestcons.docs_animation_fonciere RENAME CONSTRAINT docs_animations_animation_id_fkey
  TO docs_animation_fonciere_animation_id_fkey;

-- Leurs commentaires d'avant la fusion (copie du pg_dump). Deux tables n'en
-- avaient pas.
COMMENT ON TABLE gestcons.animation_fonciere IS 'Suivi des actions dans le cadre de l’animation foncière, avec ou sans contrat associé';

COMMENT ON COLUMN gestcons.animation_fonciere.id IS 'Identifiant unique de l''action d''animation';

COMMENT ON COLUMN gestcons.animation_fonciere.type_action_id IS 'Type d’action foncière';

COMMENT ON COLUMN gestcons.animation_fonciere.date IS 'Date à laquelle l’action a été réalisée';

COMMENT ON COLUMN gestcons.animation_fonciere.description IS 'Compte-rendu ou résumé de l’action entreprise';

COMMENT ON COLUMN gestcons.animation_fonciere.cree_par IS 'Utilisateur ayant enregistré l’action';

COMMENT ON COLUMN gestcons.animation_fonciere.date_creation IS 'Date de création de l’enregistrement';

COMMENT ON COLUMN gestcons.animation_fonciere.modifie_par IS 'Utilisateur ayant modifié l’action';

COMMENT ON COLUMN gestcons.animation_fonciere.date_modification IS 'Date de dernière modification';

COMMENT ON TABLE gestcons.animation_fonciere_parcelles IS 'Table de liaison entre les actions foncières et les parcelles concernées';

COMMENT ON COLUMN gestcons.animation_fonciere_parcelles.animation_id IS 'Identifiant de l’action foncière';

COMMENT ON COLUMN gestcons.animation_fonciere_parcelles.parcelle_id IS 'Parcelle concernée par l’action';

COMMENT ON TABLE gestcons.docs_animation_fonciere IS 'Documents liés à une action d’animation foncière (ex. comptes-rendus, photos, courriers, etc.)';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.id IS 'Identifiant unique du document';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.animation_id IS 'Référence vers l’action d’animation foncière associée';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.nom_fichier IS 'Nom original du fichier ';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.url IS 'Chemin ou URI d’accès au fichier stocké ';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.type_document IS 'Type de document (ex: compte-rendu, carte, photo, lettre, etc.)';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.date_creation IS 'Date d’ajout du document à la base (par défaut la date du jour)';

COMMENT ON COLUMN gestcons.docs_animation_fonciere.remarque IS 'Commentaire libre pour apporter un contexte ou des précisions sur le document';
COMMENT ON TABLE gestcons.animation_fonciere_utilisateur IS NULL;
COMMENT ON TABLE gestcons.animation_fonciere_acteurs IS NULL;

-- ---------------------------------------------------------------------------
-- 7. Le journal d'audit : ses deux branches d'avant
-- ---------------------------------------------------------------------------
-- La fonction telle qu'avant la fusion (pg_get_functiondef au 2026-12-19).
-- Propriétaire et droits ne changent pas.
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

  -- 2) Rattachement INDIRECT (via parcelles) : contrats et périmètres manuels.
  -- Une ligne d'audit PAR site concerné ; en pratique un seul (une parcelle
  -- n'appartient qu'à un site), le DISTINCT couvre le cas multi-sites théorique.
  -- Si rien n'est résolu (contrat sans parcelle, ou liens déjà supprimés en
  -- cascade lors d'un DELETE), aucune ligne n'est insérée.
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

  ELSIF TG_TABLE_NAME = 'animation_fonciere' THEN
    -- parcelles_base : couvre les liens vers les parcelles du site ET du
    -- périmètre élargi (fusion 2026-08).
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.animation_fonciere_parcelles afp
    JOIN gestcons.parcelles_base p ON p.id = afp.parcelle_id
    WHERE afp.animation_id = v_id AND p.site_id IS NOT NULL;

  ELSIF TG_TABLE_NAME = 'animation_contrat_agricole' THEN
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    SELECT DISTINCT TG_TABLE_NAME, TG_OP, v_id, p.site_id
    FROM gestcons.animation_contrat_agricole_parcelles acap
    JOIN gestcons.parcelles_base p ON p.id = acap.parcelle_id
    WHERE acap.animation_id = v_id AND p.site_id IS NOT NULL;

  ELSE
    -- Table auditée sans rattachement résolu : journalisée quand même (site NULL).
    INSERT INTO gestcons.audit_log (table_name, action, row_id, site_id)
    VALUES (TG_TABLE_NAME, TG_OP, v_id, NULL);
  END IF;

  RETURN NULL;  -- AFTER trigger : valeur de retour ignorée
END;
$function$;

-- ---------------------------------------------------------------------------
-- 8. Analyses : les deux vues des actions, telles qu'avant la fusion
-- ---------------------------------------------------------------------------
-- Copie du pg_dump : définition, propriétaire, commentaires, droit de lecture
-- du rôle d'Analyses.
CREATE VIEW gestcons.v_analyses_animations AS
 SELECT a.id AS animation_id,
    a.date AS date_action,
    t.libelle AS type_action,
    sal.salaries,
    COALESCE(sal.n, 0) AS nb_salaries,
    COALESCE(par.n, 0) AS nb_parcelles,
    par.sites,
    COALESCE(act.n_proprietaires, 0) AS nb_proprietaires_contactes,
    COALESCE(act.n_agriculteurs, 0) AS nb_agriculteurs_contactes,
    COALESCE(doc.n, 0) AS nb_documents
   FROM (((((gestcons.animation_fonciere a
     LEFT JOIN gestcons.dico_type_action_animation t ON ((t.id = a.type_action_id)))
     LEFT JOIN LATERAL ( SELECT string_agg(btrim((((COALESCE(u.prenom, ''::character varying))::text || ' '::text) || (COALESCE(u.nom, ''::character varying))::text)), ', '::text ORDER BY u.nom, u.prenom) AS salaries,
            (count(*))::integer AS n
           FROM (gestcons.animation_fonciere_utilisateur au
             JOIN gestcons.dico_utilisateur u ON ((u.id = au.utilisateur_id)))
          WHERE (au.animation_id = a.id)) sal ON (true))
     LEFT JOIN LATERAL ( SELECT (count(*))::integer AS n,
            string_agg(DISTINCT (pe.nom_site)::text, ', '::text ORDER BY (pe.nom_site)::text) AS sites
           FROM ((gestcons.animation_fonciere_parcelles ap
             JOIN gestcons.parcelles_base pb ON (((pb.id = ap.parcelle_id) AND pb.actif)))
             JOIN gestcons.v_analyses_perimetre pe ON ((pe.id = pb.site_id)))
          WHERE (ap.animation_id = a.id)) par ON (true))
     LEFT JOIN LATERAL ( SELECT (count(*) FILTER (WHERE (ac.type_acteur_id = 2)))::integer AS n_proprietaires,
            (count(*) FILTER (WHERE (ac.type_acteur_id = 1)))::integer AS n_agriculteurs
           FROM (gestcons.animation_fonciere_acteurs aa
             JOIN gestcons.dico_acteurs_fonciers_agricoles ac ON ((ac.id = aa.acteur_id)))
          WHERE (aa.animation_id = a.id)) act ON (true))
     LEFT JOIN LATERAL ( SELECT (count(*))::integer AS n
           FROM gestcons.docs_animation_fonciere d
          WHERE (d.animation_id = a.id)) doc ON (true));


ALTER VIEW gestcons.v_analyses_animations OWNER TO adminsig;

COMMENT ON VIEW gestcons.v_analyses_animations IS 'Onglet Analyses : une ligne par démarche d''animation foncière — appel, courriel, rencontre, réunion, visite de terrain… — menée par des salariés du CEN auprès de propriétaires ou d''exploitants. Les personnes contactées ne sont jamais nommées, seulement comptées, et le contenu des échanges n''est pas accessible. Les parcelles visées, une par ligne, sont dans v_analyses_animations_parcelles.';

COMMENT ON COLUMN gestcons.v_analyses_animations.date_action IS 'date de la démarche';

COMMENT ON COLUMN gestcons.v_analyses_animations.type_action IS 'Appel téléphonique, Envoi d''email, Rencontre individuelle, Réunion, Visite de terrain, Atelier…';

COMMENT ON COLUMN gestcons.v_analyses_animations.salaries IS 'salariés du CEN qui ont mené la démarche, prénom et nom, séparés par des virgules — pour compter PAR salarié, dépaqueter avec unnest(string_to_array(salaries, '', ''))';

COMMENT ON COLUMN gestcons.v_analyses_animations.nb_parcelles IS 'parcelles visées ; 0 pour une démarche qui n''en vise aucune en particulier (réunion, atelier…)';

COMMENT ON COLUMN gestcons.v_analyses_animations.sites IS 'sites ou secteurs dont relèvent les parcelles visées, séparés par des virgules ; vide si la démarche ne vise aucune parcelle';

COMMENT ON COLUMN gestcons.v_analyses_animations.nb_proprietaires_contactes IS 'propriétaires contactés lors de la démarche — leur identité n''est pas accessible';

COMMENT ON COLUMN gestcons.v_analyses_animations.nb_agriculteurs_contactes IS 'exploitants agricoles contactés lors de la démarche — leur identité n''est pas accessible';

COMMENT ON COLUMN gestcons.v_analyses_animations.nb_documents IS 'pièces jointes à la démarche (compte-rendu, courrier, convention…) — leur contenu n''est pas accessible';

CREATE VIEW gestcons.v_analyses_animations_parcelles AS
 SELECT a.id AS animation_id,
    a.date AS date_action,
    t.libelle AS type_action,
    pb.id AS parcelle_id,
    c.idpar AS reference_cadastrale,
    pe.id AS site_id,
    pe.nom_site,
    pe.type_site,
        CASE
            WHEN (pe.type_site = 'secteur'::text) THEN 'secteur'::text
            WHEN pb.perimetre THEN 'continuité'::text
            ELSE 'site'::text
        END AS nature
   FROM (((((gestcons.animation_fonciere_parcelles ap
     JOIN gestcons.animation_fonciere a ON ((a.id = ap.animation_id)))
     LEFT JOIN gestcons.dico_type_action_animation t ON ((t.id = a.type_action_id)))
     JOIN gestcons.parcelles_base pb ON (((pb.id = ap.parcelle_id) AND pb.actif)))
     JOIN gestcons.v_analyses_perimetre pe ON ((pe.id = pb.site_id)))
     LEFT JOIN gestcons.dico_cadastre c ON (((pb.type_parcelle_id = 1) AND (c.id = pb.parcellaire_id))));


ALTER VIEW gestcons.v_analyses_animations_parcelles OWNER TO adminsig;

COMMENT ON VIEW gestcons.v_analyses_animations_parcelles IS 'Onglet Analyses : une ligne par couple démarche d''animation foncière - parcelle visée. Une démarche y figure autant de fois qu''elle vise de parcelles : compter les animation_id DISTINCTS pour compter des démarches. Pour la commune, la surface ou la priorité d''une parcelle, joindre v_analyses_parcelles sur parcelle_id ; une parcelle de v_analyses_parcelles absente d''ici n''a jamais été démarchée.';

COMMENT ON COLUMN gestcons.v_analyses_animations_parcelles.nature IS '« site » (parcelle maîtrisée, sous contrat), « continuité » (rattachée à un site, sans contrat) ou « secteur » (parcelle d''un secteur d''intervention prioritaire)';

GRANT SELECT ON TABLE gestcons.v_analyses_animations TO terracen_analyse;

GRANT SELECT ON TABLE gestcons.v_analyses_animations_parcelles TO terracen_analyse;

-- ---------------------------------------------------------------------------
-- 9. Le déclencheur d'audit des actions agricoles
-- ---------------------------------------------------------------------------
CREATE TRIGGER trg_audit AFTER INSERT OR DELETE OR UPDATE ON gestcons.animation_contrat_agricole FOR EACH ROW EXECUTE FUNCTION gestcons.tg_audit_log();

-- ---------------------------------------------------------------------------
-- 10. Contrôle
-- ---------------------------------------------------------------------------
-- Sans écriture depuis la fusion, attendu : 130 actions foncières et 13
-- agricoles ; 893 et 9 liens aux parcelles ; 128 aux utilisateurs ; 58 et 7
-- aux acteurs ; 25 et 5 documents.
DO $$
DECLARE
  c record;
BEGIN
  SELECT * INTO c FROM retour_comptes;
  IF (SELECT count(*) FROM gestcons.animation_fonciere)
     + (SELECT count(*) FROM gestcons.animation_contrat_agricole) <> c.actions
  OR (SELECT count(*) FROM gestcons.animation_contrat_agricole) <> c.actions_a
  OR (SELECT count(*) FROM gestcons.animation_fonciere_parcelles)
     + (SELECT count(*) FROM gestcons.animation_contrat_agricole_parcelles) <> c.parcelles
  OR (SELECT count(*) FROM gestcons.animation_fonciere_utilisateur) <> c.utilisateurs - c.utilisateurs_a
  OR (SELECT count(*) FROM gestcons.animation_fonciere_acteurs)
     + (SELECT count(*) FROM gestcons.animation_contrat_agricole_acteurs) <> c.acteurs
  OR (SELECT count(*) FROM gestcons.docs_animation_fonciere)
     + (SELECT count(*) FROM gestcons.docs_animation_agricole) <> c.docs THEN
    RAISE EXCEPTION 'les comptes ne tombent pas juste après le retour : rien n''est fait';
  END IF;
END $$;

SELECT 'actions'            AS quoi,
       (SELECT count(*) FROM gestcons.animation_fonciere)                   AS foncier,
       (SELECT count(*) FROM gestcons.animation_contrat_agricole)           AS agricole
UNION ALL
SELECT 'liens aux parcelles',
       (SELECT count(*) FROM gestcons.animation_fonciere_parcelles),
       (SELECT count(*) FROM gestcons.animation_contrat_agricole_parcelles)
UNION ALL
SELECT 'liens aux utilisateurs',
       (SELECT count(*) FROM gestcons.animation_fonciere_utilisateur), NULL
UNION ALL
SELECT 'liens aux acteurs',
       (SELECT count(*) FROM gestcons.animation_fonciere_acteurs),
       (SELECT count(*) FROM gestcons.animation_contrat_agricole_acteurs)
UNION ALL
SELECT 'documents',
       (SELECT count(*) FROM gestcons.docs_animation_fonciere),
       (SELECT count(*) FROM gestcons.docs_animation_agricole);

COMMIT;
