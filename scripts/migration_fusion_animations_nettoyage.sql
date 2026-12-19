-- =============================================================================
-- Actions : suppression des vues de compatibilité de la fusion
-- =============================================================================
-- ⚠️ À PASSER SEULEMENT APRÈS LE DÉPLOIEMENT EN PRODUCTION de la version qui
-- lit gestcons.animations. Tant que la production tourne en v3.12, elle lit
-- et écrit ces neuf vues : les supprimer casserait son onglet Actions, la
-- fiche d'un acteur, la suppression d'un site et le tableau de bord.
--
-- scripts/migration_fusion_animations.sql a réuni les actions de tous les
-- domaines dans animations, animation_parcelles, animation_utilisateurs,
-- animation_acteurs et docs_animations, et laissé sous les anciens noms neuf
-- vues pour la v3.12. Ce script les retire, et rien d'autre : aucune donnée
-- n'est dans une vue.
--
-- Sans CASCADE : si un autre objet (une vue de MapCen, par exemple) s'est mis
-- à lire l'une d'elles entre-temps, la suppression échoue et rien n'est fait ;
-- le message nomme l'objet.
--
-- Le retour arrière reste possible après ce script : sa préparation
-- (scripts/migration_fusion_animations_retour_preparation.sql) recrée ces
-- vues, à l'identique.
--
-- À passer depuis le Mac, dans /Users/claude/Developpements/TerraCen :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_fusion_animations_nettoyage.sql
-- Rejouable : une vue déjà supprimée est ignorée.
-- =============================================================================

BEGIN;

SET LOCAL lock_timeout = '5s';

DO $$
DECLARE
  v text;
BEGIN
  IF to_regclass('gestcons.animations') IS NULL THEN
    RAISE EXCEPTION 'gestcons.animations manque : passer d''abord scripts/migration_fusion_animations.sql';
  END IF;
  FOREACH v IN ARRAY ARRAY['animation_fonciere', 'animation_contrat_agricole',
                           'animation_fonciere_parcelles', 'animation_contrat_agricole_parcelles',
                           'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                           'animation_contrat_agricole_acteurs', 'docs_animation_fonciere',
                           'docs_animation_agricole'] LOOP
    -- Une TABLE de ce nom n'est pas à supprimer ici : état inattendu.
    IF EXISTS (SELECT 1 FROM pg_class
                WHERE relnamespace = 'gestcons'::regnamespace
                  AND relname = v AND relkind <> 'v') THEN
      RAISE EXCEPTION 'gestcons.% existe mais n''est pas une vue : rien n''est fait', v;
    END IF;
    EXECUTE format('DROP VIEW IF EXISTS gestcons.%I', v);
  END LOOP;
END $$;

-- Contrôle : plus aucun objet de gestcons sous les anciens noms.
SELECT count(*) AS anciens_noms_restants
  FROM pg_class
 WHERE relnamespace = 'gestcons'::regnamespace
   AND relname IN ('animation_fonciere', 'animation_contrat_agricole',
                   'animation_fonciere_parcelles', 'animation_contrat_agricole_parcelles',
                   'animation_fonciere_utilisateur', 'animation_fonciere_acteurs',
                   'animation_contrat_agricole_acteurs', 'docs_animation_fonciere',
                   'docs_animation_agricole');

COMMIT;
