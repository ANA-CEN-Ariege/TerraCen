-- =============================================================================
-- Actions : trois domaines de plus, Partenariat, Veille-surveillance site et
-- Travaux de restauration
-- =============================================================================
-- Le « domaine » d'une action était jusqu'ici la table qui la porte :
-- animation_fonciere pour Foncier, animation_contrat_agricole pour Agricole.
-- Les trois nouveaux domaines vont dans animation_fonciere, qui a déjà tout ce
-- qu'il leur faut : parcelles, acteurs, utilisateurs du CEN, documents. Une
-- colonne domaine_id les distingue, valeurs du nouveau dictionnaire
-- gestcons.dico_domaine_action :
--   1 Foncier, 2 Partenariat, 3 Veille-surveillance site,
--   4 Travaux de restauration.
-- Agricole n'y figure pas : ses actions restent dans leur propre table, et le
-- domaine d'une action ne peut pas passer de l'une à l'autre.
--
-- VALEUR PAR DÉFAUT : 1 (Foncier), NOT NULL. Elle s'applique aux 130 actions
-- existantes, toutes foncières au 2026-12-17, et à toute action créée par un
-- code qui ne nomme pas la colonne.
--
-- Sans effet sur le code en service : l'INSERT d'action de la v3.12
-- (mod_actions.R) nomme ses colonnes, ses actions prennent donc le défaut
-- Foncier, et ses SELECT nomment les leurs. Les deux vues qui lisent la table,
-- v_analyses_animations et v_analyses_animations_parcelles, ont figé leurs
-- colonnes à leur création : elles ne voient pas la nouvelle, et ne sont pas
-- modifiées.
--
-- À passer depuis le Mac, dans /Users/claude/Developpements/TerraCen :
--   set -a; eval "$(grep -E '^DB_(HOST|PORT|NAME|USER|PASSWORD)=' ~/.Renviron)"; set +a
--   PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "${DB_PORT:-5432}" -U "$DB_USER" -d "$DB_NAME" \
--     -v ON_ERROR_STOP=1 -f scripts/migration_domaines_action.sql
-- Rejouable : la table, ses valeurs et la colonne ne sont créées que si elles
-- manquent.
-- =============================================================================

BEGIN;

-- Si une session tient la table des actions, échouer vite plutôt que de
-- bloquer l'application derrière soi.
SET LOCAL lock_timeout = '5s';

-- ---------------------------------------------------------------------------
-- Le dictionnaire
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS gestcons.dico_domaine_action (
  id      integer      PRIMARY KEY,
  libelle varchar(255) NOT NULL UNIQUE
);

INSERT INTO gestcons.dico_domaine_action (id, libelle) VALUES
  (1, 'Foncier'),
  (2, 'Partenariat'),
  (3, 'Veille-surveillance site'),
  (4, 'Travaux de restauration')
ON CONFLICT (id) DO NOTHING;

COMMENT ON TABLE gestcons.dico_domaine_action IS
  'Dictionnaire des domaines d''une action de la table animation_fonciere : Foncier, Partenariat, Veille-surveillance site, Travaux de restauration. Les actions agricoles ont leur propre table (animation_contrat_agricole).';

ALTER TABLE gestcons.dico_domaine_action OWNER TO adminsig;
-- Lu par l'application, et par shiny_lecteur comme les autres dictionnaires
-- des actions.
GRANT SELECT ON gestcons.dico_domaine_action TO shiny, shiny_lecteur;

-- ---------------------------------------------------------------------------
-- La colonne
-- ---------------------------------------------------------------------------
ALTER TABLE gestcons.animation_fonciere
  ADD COLUMN IF NOT EXISTS domaine_id integer NOT NULL DEFAULT 1
    CONSTRAINT animation_fonciere_domaine_id_fkey
    REFERENCES gestcons.dico_domaine_action (id);

COMMENT ON COLUMN gestcons.animation_fonciere.domaine_id IS
  'Domaine de l''action (dico_domaine_action) ; Foncier par défaut';

-- ---------------------------------------------------------------------------
-- Contrôle : au 2026-12-17, 4 domaines et 130 actions, toutes Foncier
-- ---------------------------------------------------------------------------
SELECT (SELECT count(*) FROM gestcons.dico_domaine_action)           AS domaines,
       count(*)                                                       AS actions,
       count(*) FILTER (WHERE domaine_id = 1)                         AS actions_foncier
  FROM gestcons.animation_fonciere;

COMMIT;
