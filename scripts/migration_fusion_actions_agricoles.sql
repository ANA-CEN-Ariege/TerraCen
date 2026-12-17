-- =============================================================================
-- Actions : les actions agricoles rejoignent animation_fonciere, domaine
-- Agricole
-- =============================================================================
-- PRÉREQUIS : scripts/migration_domaines_action.sql (dico_domaine_action et
-- animation_fonciere.domaine_id). Le script s'arrête s'il n'est pas passé.
--
-- La table animation_contrat_agricole n'avait plus de raison d'être à part :
-- sa colonne de contrat a disparu, sa colonne interlocuteur n'a jamais été
-- remplie, et ses actions ne pouvaient pas nommer les salariés du CEN. Chaque
-- action agricole est déplacée dans animation_fonciere, au domaine Agricole
-- (id 5, ajouté ici) :
--   - l'action, avec un NOUVEL id : les deux tables numérotaient chacune de
--     leur côté, le n° 27 existe des deux. Auteur, date de création et
--     dernière modification sont gardés. La date passe d'un horodatage à une
--     date ; toutes sont à minuit au 2026-12-17, rien n'est donc perdu ;
--   - ses liens aux parcelles et aux acteurs ;
--   - ses documents, dans docs_animation_fonciere, avec un nouvel id. Leur
--     url ne change pas : les fichiers restent dans docs/animation_A_<ancien
--     id>/ sur le serveur, AUCUN fichier n'est déplacé. L'application lit le
--     chemin dans l'url, et efface fichier par fichier, jamais un dossier.
-- puis l'action est retirée des tables agricoles.
--
-- interlocuteur : si une action à déplacer en a un, le script s'arrête plutôt
-- que de le perdre.
--
-- LES ANCIENNES TABLES SONT GARDÉES, vides. La v3.12 en production les lit et
-- y écrit encore. Jusqu'au déploiement en production de la version suivante :
--   - la production montre les actions agricoles déplacées comme « Foncier »,
--     car elle ne connaît pas les domaines. Elles y restent modifiables, et
--     leur domaine n'est pas touché ;
--   - une action Agricole créée en production va dans l'ancienne table, et le
--     test ne la voit pas.
-- REJOUER CE SCRIPT juste après le déploiement de la production : il déplace
-- ce qui a été créé entre-temps, et ne fait rien s'il n'y a rien. Les tables
-- vides seront supprimées plus tard, par un script à part.
--
-- La correspondance ancien id -> nouvel id est affichée à la fin. Le
-- déclencheur d'audit note aussi chaque action insérée dans
-- animation_fonciere et retirée de animation_contrat_agricole.
--
-- À passer depuis le Mac, dans /Users/claude/Developpements/TerraCen :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_fusion_actions_agricoles.sql
-- =============================================================================

BEGIN;

-- Si une session tient l'une des tables, échouer vite plutôt que de bloquer
-- l'application derrière soi.
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regclass('gestcons.dico_domaine_action') IS NULL
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns
                     WHERE table_schema = 'gestcons' AND table_name = 'animation_fonciere'
                       AND column_name = 'domaine_id') THEN
    RAISE EXCEPTION 'passer d''abord scripts/migration_domaines_action.sql';
  END IF;
END $$;

-- Personne n'écrit dans les tables agricoles pendant le déplacement : la
-- production y crée encore des actions.
LOCK TABLE gestcons.animation_contrat_agricole,
           gestcons.animation_contrat_agricole_parcelles,
           gestcons.animation_contrat_agricole_acteurs,
           gestcons.docs_animation_agricole
  IN SHARE ROW EXCLUSIVE MODE;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM gestcons.animation_contrat_agricole
              WHERE NULLIF(btrim(interlocuteur), '') IS NOT NULL) THEN
    RAISE EXCEPTION 'une action agricole a un interlocuteur : le reporter (dans sa description) avant la fusion';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- Le domaine Agricole
-- ---------------------------------------------------------------------------
INSERT INTO gestcons.dico_domaine_action (id, libelle) VALUES (5, 'Agricole')
ON CONFLICT (id) DO NOTHING;

COMMENT ON TABLE gestcons.dico_domaine_action IS
  'Dictionnaire des domaines d''une action (animation_fonciere.domaine_id) : Foncier, Partenariat, Veille-surveillance site, Travaux de restauration, Agricole. Agricole (5) depuis la fusion des actions agricoles (scripts/migration_fusion_actions_agricoles.sql).';

-- ---------------------------------------------------------------------------
-- Les nouveaux numéros
-- ---------------------------------------------------------------------------
-- Dans l'ordre des anciens numéros.
DROP TABLE IF EXISTS pg_temp.fusion_actions;
CREATE TEMP TABLE fusion_actions ON COMMIT DROP AS
  SELECT s.ancien_id,
         nextval('gestcons.animation_fonciere_id_seq')::int AS nouvel_id
    FROM (SELECT id AS ancien_id FROM gestcons.animation_contrat_agricole
           ORDER BY id) s;

-- ---------------------------------------------------------------------------
-- Les actions, leurs liens et leurs documents
-- ---------------------------------------------------------------------------
INSERT INTO gestcons.animation_fonciere
       (id, type_action_id, date, description, domaine_id,
        cree_par, date_creation, modifie_par, date_modification)
SELECT f.nouvel_id, a.type_action_id, a.date::date, a.description, 5,
       a.cree_par, a.date_creation, a.modifie_par, a.date_modification
  FROM gestcons.animation_contrat_agricole a
  JOIN fusion_actions f ON f.ancien_id = a.id;

INSERT INTO gestcons.animation_fonciere_parcelles (animation_id, parcelle_id)
SELECT f.nouvel_id, l.parcelle_id
  FROM gestcons.animation_contrat_agricole_parcelles l
  JOIN fusion_actions f ON f.ancien_id = l.animation_id;

INSERT INTO gestcons.animation_fonciere_acteurs (animation_id, acteur_id)
SELECT f.nouvel_id, l.acteur_id
  FROM gestcons.animation_contrat_agricole_acteurs l
  JOIN fusion_actions f ON f.ancien_id = l.animation_id;

INSERT INTO gestcons.docs_animation_fonciere
       (animation_id, nom_fichier, url, type_document, date_creation, remarque)
SELECT f.nouvel_id, d.nom_fichier, d.url, d.type_document, d.date_creation, d.remarque
  FROM gestcons.docs_animation_agricole d
  JOIN fusion_actions f ON f.ancien_id = d.animation_id
 ORDER BY d.id;

-- ---------------------------------------------------------------------------
-- Retrait des anciennes tables (gardées, vides)
-- ---------------------------------------------------------------------------
DELETE FROM gestcons.docs_animation_agricole d
 USING fusion_actions f WHERE f.ancien_id = d.animation_id;
DELETE FROM gestcons.animation_contrat_agricole_parcelles l
 USING fusion_actions f WHERE f.ancien_id = l.animation_id;
DELETE FROM gestcons.animation_contrat_agricole_acteurs l
 USING fusion_actions f WHERE f.ancien_id = l.animation_id;
DELETE FROM gestcons.animation_contrat_agricole a
 USING fusion_actions f WHERE f.ancien_id = a.id;

COMMENT ON TABLE gestcons.animation_contrat_agricole IS
  'VIDÉE : ses actions sont dans animation_fonciere, domaine Agricole (scripts/migration_fusion_actions_agricoles.sql). Gardée tant que la production lit cette table ; à supprimer ensuite, avec ses tables de liens et docs_animation_agricole.';

-- ---------------------------------------------------------------------------
-- Contrôle. Au premier passage, le 2026-12-17 : 13 actions, 9 liens aux
-- parcelles, 7 aux acteurs, 5 documents déplacés, et 0 restant. Au passage
-- suivant : ce qui a été créé en production entre-temps.
-- ---------------------------------------------------------------------------
SELECT (SELECT count(*) FROM fusion_actions)                                   AS actions_deplacees,
       (SELECT count(*) FROM gestcons.animation_fonciere_parcelles l
          JOIN fusion_actions f ON f.nouvel_id = l.animation_id)              AS liens_parcelles,
       (SELECT count(*) FROM gestcons.animation_fonciere_acteurs l
          JOIN fusion_actions f ON f.nouvel_id = l.animation_id)              AS liens_acteurs,
       (SELECT count(*) FROM gestcons.docs_animation_fonciere d
          JOIN fusion_actions f ON f.nouvel_id = d.animation_id)              AS documents,
       (SELECT count(*) FROM gestcons.animation_fonciere WHERE domaine_id = 5) AS actions_agricoles,
       (SELECT count(*) FROM gestcons.animation_contrat_agricole)
     + (SELECT count(*) FROM gestcons.animation_contrat_agricole_parcelles)
     + (SELECT count(*) FROM gestcons.animation_contrat_agricole_acteurs)
     + (SELECT count(*) FROM gestcons.docs_animation_agricole)                 AS restant_anciennes_tables;

\echo ''
\echo '--- correspondance des numéros (ancien n° d''action agricole -> nouveau)'
SELECT ancien_id, nouvel_id FROM fusion_actions ORDER BY ancien_id;

COMMIT;
