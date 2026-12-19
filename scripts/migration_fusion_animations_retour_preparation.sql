-- =============================================================================
-- Retour arrière de la fusion des actions : PRÉPARATION
-- (étape 1 de la marche à suivre de scripts/migration_fusion_animations_retour.sql)
-- =============================================================================
-- Ne perd rien, ne modifie aucune donnée, peut se repasser.
--
--   1. Si le nettoyage (scripts/migration_fusion_animations_nettoyage.sql) a
--      retiré les neuf vues de compatibilité, les recrée à l'identique (copie
--      de la section 6 de scripts/migration_fusion_animations.sql). La v3.12
--      tourne alors de nouveau sur la base fusionnée : on peut remettre son
--      code sur le test et la production AVANT le retour, sans coupure. Si
--      elles sont en place, rien n'est touché.
--   2. Liste ce que le retour perdrait s'il passait maintenant :
--        - le domaine des actions Partenariat, Veille-surveillance site et
--          Travaux de restauration, qui redeviendront foncières ;
--        - les utilisateurs CEN liés à des actions agricoles, liens qui seront
--          supprimés.
--      Pour garder l'information, la reporter avant le retour, dans la
--      description de l'action par exemple. La sauvegarde de l'étape 3 du
--      retour la garde aussi.
--
-- VERROUS. Aucun si les vues sont en place. Sinon, le temps de les créer, une
-- fraction de seconde, sans gêner l'application : les tables d'actions
-- restent lisibles et modifiables.
--
-- À passer depuis le Mac, dans /Users/claude/Developpements/TerraCen :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_fusion_animations_retour_preparation.sql
-- =============================================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '15s';

-- ---------------------------------------------------------------------------
-- 0. Préalables
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  t text;
  nb_vues int := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_class
                  WHERE relnamespace = 'gestcons'::regnamespace
                    AND relname = 'animations' AND relkind = 'r') THEN
    RAISE EXCEPTION 'gestcons.animations n''est pas une table : la fusion n''est pas en place, il n''y a rien à préparer';
  END IF;
  FOREACH t IN ARRAY ARRAY['animation_fonciere', 'animation_contrat_agricole',
                           'animation_fonciere_parcelles', 'animation_contrat_agricole_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'animation_contrat_agricole_acteurs', 'docs_animation_fonciere',
                           'docs_animation_agricole'] LOOP
    IF EXISTS (SELECT 1 FROM pg_class
                WHERE relnamespace = 'gestcons'::regnamespace
                  AND relname = t AND relkind <> 'v') THEN
      RAISE EXCEPTION 'gestcons.% existe et n''est pas une vue de compatibilité : état inattendu', t;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_class
                WHERE relnamespace = 'gestcons'::regnamespace
                  AND relname = t AND relkind = 'v') THEN
      nb_vues := nb_vues + 1;
    END IF;
  END LOOP;
  -- Le nettoyage les retire toutes en une transaction : toutes ou aucune.
  IF nb_vues NOT IN (0, 9) THEN
    RAISE EXCEPTION '% vue(s) de compatibilité sur 9 : état inattendu', nb_vues;
  END IF;
END $$;

SELECT NOT EXISTS (SELECT 1 FROM pg_class
                    WHERE relnamespace = 'gestcons'::regnamespace
                      AND relname = 'animation_fonciere') AS recreer_vues \gset

-- ---------------------------------------------------------------------------
-- 1. Les vues de compatibilité, si le nettoyage les a retirées
-- ---------------------------------------------------------------------------
\if :recreer_vues
\echo 'Le nettoyage a retiré les vues de compatibilité : elles sont recréées.'
-- >>> début de la copie (section 6 de scripts/migration_fusion_animations.sql)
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
-- <<< fin de la copie
\else
\echo 'Les neuf vues de compatibilité sont en place : rien à recréer.'
\endif

COMMIT;

-- ---------------------------------------------------------------------------
-- 2. Ce que le retour perdrait s'il passait maintenant (lecture seule)
-- ---------------------------------------------------------------------------
\echo ''
\echo '--- actions d''un domaine sans équivalent : elles redeviendraient foncières'
SELECT a.id, d.libelle AS domaine, a.date, t.libelle AS type_action
  FROM gestcons.animations a
  JOIN gestcons.dico_domaine_animation d ON d.id = a.domaine_animation_id
  LEFT JOIN gestcons.dico_type_action_animation t ON t.id = a.type_action_id
 WHERE a.domaine_animation_id NOT IN (1, 2)
 ORDER BY a.id;

\echo '--- utilisateurs CEN liés à une action agricole : ces liens seraient supprimés'
SELECT au.animation_id, au.utilisateur_id,
       btrim(COALESCE(u.prenom, '') || ' ' || COALESCE(u.nom, '')) AS utilisateur
  FROM gestcons.animation_utilisateurs au
  JOIN gestcons.animations a ON a.id = au.animation_id AND a.domaine_animation_id = 2
  LEFT JOIN gestcons.dico_utilisateur u ON u.id = au.utilisateur_id
 ORDER BY 1, 2;

\echo '--- où irait chaque action'
SELECT CASE WHEN domaine_animation_id = 2 THEN 'agricole' ELSE 'foncière' END AS famille,
       count(*) AS actions
  FROM gestcons.animations
 GROUP BY 1
 ORDER BY 1;
