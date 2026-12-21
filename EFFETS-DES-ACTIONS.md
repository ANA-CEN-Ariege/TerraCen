# Effets des actions

Ce document décrit, pour chaque geste de l'interface, **ce qui est écrit en
base et ce qui se déclenche en plus**. Il est tiré du code, module par module,
et sert à répondre à la question « qu'est-ce que ça touche, au juste ? » avant
de modifier ou de supprimer quelque chose.

Les noms entre parenthèses sont les identifiants des observateurs Shiny, pour
retrouver le code.

---

## Conventions transversales

Quatre mécanismes reviennent partout et ne sont pas répétés dans chaque fiche.

| Mécanisme | Ce qu'il fait |
|---|---|
| `contrats_update_trigger` | Déclencheur **global**. Toute écriture de parcelle de site ou de contrat l'incrémente, et cinq modules rechargent alors leurs données — y compris les onglets masqués. Dans la Stratégie foncière, seuls la promotion, la suppression d'un secteur et un retrait qui détache des actions le font. |
| `acteurs_existants_rv` | Liste partagée des acteurs. Rafraîchie après création d'acteurs propriétaires ; les tableaux Acteurs et les sélecteurs de Contrats suivent. |
| `invalidate_sites_coords_cache()` | Vide le cache des coordonnées de sites, utilisé par les marqueurs de la carte générale. |
| `log_action()` | Trace applicative (horodatage, utilisateur, IP) dans le journal Shiny. Distincte du trigger `trg_audit` en base, qui n'existe **pas** sur les tables de liaison de contrats. |

**Transactions** — depuis la v2.0, les écritures multiples sont atomiques et
toute erreur SQL remonte. Les chemins qui restent hors transaction sont
signalés dans les fiches.

**Deux instances, une base** — TerraCEN et TerraCEN-Test écrivent dans la
même base. Chacune est un seul processus R, qui exécute un geste à la fois :
deux écritures ne se croisent qu'entre les deux instances, ou avec une autre
session ouverte sur la base (psql, autre application). Un geste qui attend un
verrou fige son instance, pour tous ses utilisateurs, le temps de l'attente :
un instant face à l'autre instance, dont les transactions sont brèves, mais
sans limite face à une session restée ouverte. Deux gestes qui prennent les
mêmes verrous dans des ordres différents peuvent s'interbloquer : PostgreSQL
le détecte en une seconde et annule l'un des deux, sans rien laisser à moitié
s'il écrivait en une transaction. Les fiches nomment les croisements
plausibles, sans prétendre les épuiser ; un geste annulé affiche l'erreur
brute de PostgreSQL, sauf mention contraire.

Les fiches décrivent les gestes de la version courante, entre eux. Entre deux
releases, la prod a une version de retard sur le test : ses gestes gardent
leurs anciens défauts — les notes « Jusqu'à la v… » en signalent les
principaux —, peuvent s'interbloquer autrement avec ceux du test, et affichent
alors l'erreur brute.

Sans même de concurrence, une fenêtre ou une confirmation montre la base telle
qu'elle était à son ouverture : deux personnes, ou deux onglets, suffisent pour
qu'elle soit périmée au moment d'enregistrer. Les fiches disent quels gestes
relisent alors leur sélection.

**Lignes de zonage** — `parcelles_protection` croise les parcelles avec les
zonages environnementaux de `dico_protection` (ZNIEFF, Natura 2000, APPB,
réserves) et donne la surface concernée. Ces lignes sont calculées hors de
l'application : TerraCEN n'en crée pas et ne les lit pas. Il efface celles
d'une parcelle qu'il supprime, car leur clé, en `NO ACTION`, empêcherait
sinon la suppression. L'export FCEN ne les lit pas non plus : il prend la vue
matérialisée `vm_parcelles_protection` pour les parcelles cadastrales, et
croise `dico_protection` à la volée pour les périmètres dessinés.

---

## Site

### Créer un site (`create_site`)

En **une transaction** :

1. `sites` — la fiche.
2. `sites_statuts` — le statut initial.
3. `contrats_fonciers` — **un contrat par défaut est créé automatiquement**, nommé d'après le site (tronqué à 240 caractères).
4. `responsable_sites`, `conservateur_benevole`, `animateur_sites` — si renseignés.

Puis : cache des coordonnées invalidé, déclencheur global incrémenté.

> Si l'insertion du site échoue, un `stop()` force le rollback : rien n'est écrit.

### Modifier un site (`update_site`)

En **une transaction**, jusqu'à neuf écritures sur cinq tables :

1. `sites` — la fiche.
2. `sites_statuts` — si le statut change : clôture de la ligne courante puis insertion de la nouvelle.
3. `responsable_sites` et `conservateur_benevole` — via `maj_role_site()`, voir **Rôles de site** plus bas.
4. `animateur_sites` — désactivation des animateurs retirés, `INSERT … ON CONFLICT DO UPDATE` pour les autres.

Puis : cache des coordonnées invalidé, sélecteur de sites rechargé.

### Supprimer un site (`supprimer_site_confirm`)

**Administrateur seulement**, depuis le bouton « Supprimer ce site » de la
fiche. La confirmation inventorie ce qui partira, et ne s'active qu'une fois
le nom du site tapé.

En **une transaction** — après l'étape 1, dans l'ordre des clés étrangères,
celui de `scripts/delete_site.sql`, à ceci près que la source géométrique part
avant les lignes de zonage :

1. `sites`, puis `parcelles_base` — le site, puis ses parcelles du site (pas celles de la continuité), sont verrouillés jusqu'à la fin, avant tout autre ordre ; l'inventaire est relu sous ces verrous. Une écriture déjà engagée est attendue : sur le site, son enregistrement ou une autre suppression ; sur ses parcelles, bascule, fiche d'un élément, édition en masse, enregistrement des parcelles d'un contrat, « Retirer du site ». L'insertion d'une ligne qui s'y rattache (rôle, lien à un document de gestion, parcelle ajoutée au site, lien d'action…), non.
2. Les liens des parcelles du site et de sa continuité : contrats fonciers et agricoles, actions, sources géométriques, lignes de zonage.
3. Les **actions dont toutes les parcelles étaient sur ce site** : leurs documents, leurs liens d'acteurs et d'utilisateurs, puis l'action.
4. Le **contrat de préfiguration**, s'il est resté tel que la création du site l'a fait : même nom, même remarque, ni acteur, ni document, ni parcelle sur un autre site.
5. `parcelles_base` — le trigger `trg_del_perimetre_manuel` purge le polygone des parcelles manuelles —, et `parcelles_perimetre_old` tant qu'elle existe.
6. `docs_gestion_sites`, `sites_statuts`, `responsable_sites`, `conservateur_benevole`, `animateur_sites`, `carto_habitat`, `ouverture_public_sites`, puis `sites`.

Lancés pendant la suppression, les gestes cités à l'étape 1 l'attendent à leur
tour. Une ligne rattachée au site ou à l'une de ses parcelles, posée pendant
la suppression, part avec le reste si elle est validée avant que la
suppression n'en vide la table ; posée après, ou pas encore validée à ce
moment-là, elle la fait échouer sur une clé étrangère, avec le message brut de
PostgreSQL : rien n'est supprimé. Un statut, lui, part toujours avec le site.
Face aux gestes qui ne verrouillent pas d'abord le site ou ses parcelles
(ajout de parcelles au site avec le contrat de préfiguration, suppression
d'une action…), un interblocage reste possible : une suppression annulée dit
qu'une autre modification avait lieu, et invite à réessayer. Après un échec,
la confirmation est fermée — l'indicateur d'attente l'a remplacée : il faut
la rouvrir, et retaper le nom.

Puis, la transaction validée : fichiers des actions supprimées effacés du
disque, cache des coordonnées invalidé, sélecteur de sites et liste des
contrats rechargés, déclencheur global incrémenté.

> Jusqu'à la v3.13, rien n'était verrouillé d'abord : face à l'enregistrement
> du site, à la bascule, à la fiche, à l'édition en masse, à l'enregistrement
> des parcelles d'un contrat ou à « Retirer du site », au même instant, depuis
> l'autre instance, la suppression pouvait s'interbloquer avec eux, et
> affichait alors l'erreur brute — comme face aux retraits de la continuité et
> d'un secteur, qui retirent la source et le zonage dans l'autre ordre. La
> suppression de la prod (v3.13) le fait encore, jusqu'à la prochaine release.

> **Jamais supprimés** : les autres contrats, même sans plus aucune parcelle —
> la confirmation les nomme, pour qu'on les traite dans l'onglet Contrats —,
> et les documents de gestion, dont seul le lien au site part.

---

## Rôles de site — responsable et bénévole conservateur

Les deux passent par `maj_role_site()` (helpers.R), qui distingue trois gestes.
**L'historique des périodes est conservé** : rien n'est jamais supprimé.

| Saisie | Écriture |
|---|---|
| Même personne, date modifiée | **Correction** — la ligne en cours est modifiée, aucune période ouverte |
| Personne différente | La période en cours est close (`date_fin`, `actif = FALSE`), une nouvelle s'ouvre |
| Plus personne | Clôture seule |
| Personne ayant déjà tenu le rôle **à cette même date** | Sa ligne est rouverte, pas dupliquée |

Appelé depuis trois endroits : les deux blocs de la fiche d'un site, et la
fiche d'un secteur.

---

## Secteur d'intervention prioritaire

### Créer ou modifier un secteur (`enregistrer`)

1. `sites` — insertion ou mise à jour, avec `type_site_id = 2`.
2. `responsable_sites` — via `maj_role_site()`.

Le bouton reste inactif tant que les six champs obligatoires ne sont pas
renseignés.

### Ajouter des parcelles (`ajouter_au_secteur`)

1. `parcelles_base` — insertion avec `perimetre = true` et la priorité choisie.
2. `parcelles_sources_geom` — la liaison de source géométrique, obligatoire.

> Contrairement à l'ajout à un site ou à une continuité, **les propriétaires ne
> sont pas créés en acteurs** sur ce chemin.

### Retirer des parcelles (`parc_retirer`, `retrait_lot_confirm`)

Pour les actions, même règle qu'à la suppression d'un secteur. La
confirmation dit combien d'actions perdent un lien et nomme celles qui seront
supprimées. Elle vient toujours depuis le pied de carte
(`retirer_selection_secteur`), même pour une seule parcelle ; depuis la fiche
d'une parcelle (`parc_retirer`), seulement si une action la vise
(`parc_retirer_confirm`), et « Annuler » y rouvre la fiche. En **une
transaction** :

1. `animation_parcelles` — les liens d'action de ces parcelles.
2. Les **actions qui n'ont plus aucune parcelle**, parmi celles qui en perdaient une ici : leurs documents, leurs liens d'acteurs et d'utilisateurs, puis l'action (`retirer_actions_parcelles()`, helpers.R). Une action qui n'avait déjà plus de parcelle n'est pas touchée. Ce qu'a annoncé la confirmation est un plafond : si, entre-temps, une autre session a lié une action de plus à ces parcelles, privé de ses autres parcelles une action annoncée comme gardée, ou joint un document à une action annoncée comme supprimée, tout est annulé.
3. `parcelles_sources_geom` et `parcelles_protection` (les lignes de zonage) — liaisons en `NO ACTION`, qui doivent partir avant la parcelle.
4. `perimetre_parcellaire_manuel` — le polygone des parcelles dessinées, avant la parcelle qui le désigne.
5. `parcelles_base`.

Puis, la transaction validée : fichiers des actions supprimées effacés du
disque, et déclencheur global incrémenté si des liens d'action sont partis.

### Promouvoir un secteur en site (`promo_confirm`)

Le secteur **devient** le site, il ne lui en crée pas un nouveau :

1. `sites` — `type_site_id` passe de 2 à 1, et les champs du formulaire sont appliqués.
2. `sites_statuts` — statut initial du nouveau site.
3. `parcelles_base` — les parcelles **sélectionnées** passent `perimetre = FALSE` : elles deviennent parcelles du site.
4. `contrats_foncier_parcelles` — ces parcelles sont rattachées au contrat choisi.
5. `parcelles_base` — **toutes** les priorités du site sont remises à `NULL`, y compris celles de la continuité.

Les parcelles non sélectionnées restent en `perimetre = true` : elles
deviennent la continuité du nouveau site. Puis le déclencheur global est
incrémenté et le nouveau site est ouvert dans l'onglet Sites.

### Supprimer un secteur (`supprimer_confirm`)

**Même code que la suppression d'un site** (`supprimer_site_complet()`,
helpers.R), donc même transaction, même ordre et mêmes exceptions : le
secteur part avec ses parcelles et leurs liens, les actions qui n'avaient de
parcelles que chez lui, son contrat de préfiguration s'il en a gardé un intact
de quand il était un site, ses statuts et ses rôles. La confirmation
inventorie ce qui partira, et ne s'active qu'une fois le nom du secteur tapé.

Seule la ligne du secteur est verrouillée d'abord : ses parcelles (toutes en
`perimetre = true`) ne le sont pas, car le retrait de parcelles d'un secteur
en retire les liens avant de toucher la parcelle, et s'interbloquerait avec
ce verrou. Une promotion du secteur en site, la mise à jour du secteur par
« Enregistrer » ou une autre suppression, déjà engagées, sont attendues ; un
secteur promu en site pendant l'attente n'est plus un secteur, et sa
suppression est refusée (« ce secteur n'existe plus »). Le responsable,
qu'« Enregistrer » écrit ensuite dans une autre transaction, n'est pas
attendu : selon le moment, il part avec le secteur, fait échouer la
suppression sur une clé étrangère (message brut), ou échoue lui-même. Une
suppression annulée par un interblocage le dit, comme pour un site, et sa
confirmation est de même fermée.

**Droits** : un administrateur peut supprimer tout secteur ; son responsable,
seulement un secteur **sans parcelle**. Ce second cas est revérifié dans la
transaction, qui est refusée si des parcelles y sont arrivées entre-temps.

Puis, la transaction validée : fichiers des actions supprimées effacés,
cache des coordonnées invalidé, liste des secteurs rechargée, déclencheur
global incrémenté.

---

## Parcelle

### Ajouter des parcelles à un site (`valider_contrat_global`)

1. `parcelles` — insertion, avec les valeurs par défaut de maîtrise.
2. `parcelles_sources_geom` — source géométrique (4 = PCI pour le cadastre, 2 = numérisation manuelle).
3. `perimetre_parcellaire_manuel` — pour les polygones dessinés.
4. `contrats_foncier_parcelles` — rattachement au contrat choisi, **obligatoire**.
5. **Création des acteurs propriétaires** — `creer_acteurs_proprietaires()`, puis rafraîchissement de la liste partagée si des acteurs ont été insérés.

Puis : cache des coordonnées invalidé, déclencheur global incrémenté.

> Seules les **personnes physiques** deviennent acteurs : le filtre porte sur
> `dnomus`. Les personnes morales — communes, GFA, ONF, État — sont écartées.

### Ajouter des parcelles à la continuité (`add_to_perimetre`)

1. `parcelles_base` — insertion avec `perimetre = true`.
2. `parcelles_sources_geom`.
3. **Création des acteurs propriétaires**, comme ci-dessus.

Aucun contrat n'est rattaché : une parcelle de continuité n'en porte pas.

### Retirer des parcelles de la continuité (`perimetre_retirer_confirm`)

Confirmation obligatoire, qui fige la sélection : elle dit combien d'actions
perdent un lien et nomme celles qui seront supprimées. En **une
transaction** :

1. `animation_parcelles`, puis les actions restées sans aucune parcelle, avec leurs documents — même règle, et même plafond fixé par la confirmation, que pour un secteur : voir **Retirer des parcelles** plus haut.
2. `parcelles_sources_geom` et `parcelles_protection` (les lignes de zonage), puis `parcelles_base`.

Les parcelles ne deviennent **pas** des parcelles du site. Puis, la
transaction validée : fichiers des actions supprimées effacés du disque,
déclencheur global incrémenté.

> Un refus de la base annule tout et s'affiche en erreur. Jusqu'à la v3.13, ce
> retrait passait hors transaction : un refus — une parcelle visée par une
> action — était annoncé comme un succès, « 0 parcelle(s) retirée(s) ». Il
> laissait aussi les lignes de zonage : une parcelle basculée du site avec les
> siennes ne pouvait plus être retirée de la continuité.

### Basculer des parcelles de la continuité vers le site (`bascule_confirm`)

1. `parcelles_base` — `perimetre` passe à `FALSE`.
2. `contrats_foncier_parcelles` — rattachement au contrat choisi.

Les acteurs ne sont pas recréés : ils l'ont déjà été à l'ajout en continuité.

### Basculer des parcelles du site vers la continuité (`confirm_bascule_vers_perimetre`)

Depuis le pied de carte, « ➡️ Basculer en continuité (N) » (`site_sel_basculer`).
Le bouton n'est offert que si les parcelles retenues sont toutes cadastrales,
chacune liée à un contrat foncier au moins, et ces contrats tous en cours
d'élaboration (`.bascule_ecarts`) : la maîtrise n'y est pas acquise. Les
contrats agricoles n'entrent pas dans cette règle ; leurs liaisons partent
pourtant aussi. Calculée au rendu du pied de carte, la règle est revérifiée au
clic, puis à la confirmation : un contrat devenu actif depuis, ou une liaison
posée vers un contrat actif, fait refuser la bascule (« Bascule impossible »).
Le refus nomme les parcelles écartées (cinq au plus, puis « … »), chacune avec
son motif — ses contrats fonciers hors élaboration et leur statut, ou « aucun
contrat foncier » —, et invite à les retirer de la sélection, ou à la vider
s'il y en a plus de cinq, ou si aucune ne remplit la règle ; le bouton
disparaît du pied de carte. La sélection est relue au clic : les parcelles qui
ne sont plus du site sont écartées (« Rien à basculer » s'il n'en reste
aucune), et une erreur de la base est dite comme telle (« Vérification
impossible »), au lieu de ne rien faire. Confirmation obligatoire, qui fige le
site et les parcelles. En **une transaction** :

1. `parcelles_base` — les parcelles sont verrouillées jusqu'à la fin, si elles sont encore du site : une seule retirée ou déjà basculée depuis l'ouverture de la confirmation, et rien n'est écrit ; le message invite à annuler, puis à recommencer. Une écriture déjà engagée sur l'une d'elles est attendue : la fiche « Modifier les infos » d'un élément, l'enregistrement des parcelles d'un contrat, l'édition en masse, « Retirer du site » ou la suppression du site — la bascule est alors refusée si la parcelle n'est plus du site —, ou l'insertion d'une ligne qui s'y rattache (liaison de contrat, lien d'action…).
2. `contrats_foncier_parcelles` (lecture) — la règle du bouton est revérifiée sous ce verrou, liaisons posées par l'écriture attendue comprises : une seule parcelle qui ne la remplit plus, et rien n'est écrit ; le refus la nomme et invite à annuler, puis à la retirer de la sélection (ou à la vider). Le statut d'un contrat n'est pas verrouillé : un changement validé pendant la bascule, après cette lecture, revient au même que s'il la suivait.
3. `contrats_foncier_parcelles` et `contrats_agricoles_parcelles` — **les liaisons de contrat sont supprimées**, y compris celles que l'écriture attendue vient de poser, quand elles n'ont pas fait refuser la bascule (contrat foncier en cours d'élaboration, contrat agricole).
4. `parcelles_base` — `perimetre` passe à `TRUE`.

Un refus laisse la confirmation ouverte. Puis, la transaction validée :
confirmation fermée, sélection vidée, déclencheur global incrémenté. Les liens
d'action, la source géométrique et les lignes de zonage suivent la parcelle en
continuité ; ils partent à son retrait de la continuité.

Pendant la bascule, la fiche d'un élément, les parcelles d'un contrat
enregistrées avec l'une de ces parcelles, ou une édition en masse qui en retient
une, l'attendent, puis sont refusées. « Retirer du site » l'attend aussi, puis
est refusé ; la suppression du site l'attend, puis supprime la parcelle avec la
continuité. L'ajout de parcelles au site, lui, ne revérifie pas la parcelle :
pour une parcelle devenue du site entre la sélection et l'enregistrement, il
attendrait la bascule, puis poserait son contrat sur la parcelle passée en
continuité.

Un geste qui insère des lignes rattachées à plusieurs parcelles sans les avoir
verrouillées d'abord (création d'une action…) peut les verrouiller dans un
autre ordre que la bascule.
L'enregistrement des parcelles d'un contrat, lui, retire sans les verrouiller
les liaisons des parcelles que sa fenêtre désélectionne, dans un ordre qui peut
différer de celui de la bascule (cas rare, deux parcelles au moins). Si l'un
de ces gestes croise la bascule au même instant, depuis l'autre instance, les
deux peuvent s'interbloquer : PostgreSQL annule alors l'un des deux, sans rien
laisser à moitié. Une bascule annulée dit qu'une autre modification avait lieu,
et sa confirmation reste ouverte pour réessayer ; un enregistrement des
parcelles d'un contrat le dit aussi ; les autres gestes, s'ils sont annulés,
affichent l'erreur brute de PostgreSQL (« deadlock detected »).

> Jusqu'à la v3.13, les liaisons étaient supprimées avant le verrou : une
> fiche, ou les parcelles d'un contrat, enregistrées pendant la bascule
> pouvaient poser un contrat sur une parcelle qui finissait en continuité. Et
> une erreur de la base au clic ne faisait rien, sans un mot. La règle du
> bouton n'était revérifiée ni au clic ni à la confirmation : la bascule
> retirait en silence la liaison d'un contrat devenu actif, ou posée vers un
> contrat actif, depuis le rendu du pied de carte. La bascule de la prod
> (v3.13) le fait encore, jusqu'à la prochaine release.
>
> Depuis la prod (v3.13), jusqu'à la prochaine release, la fiche,
> l'enregistrement des parcelles d'un contrat et l'édition en masse ne
> revérifient pas la parcelle : lancés pendant une bascule, ils l'attendent,
> puis posent leur contrat — et, pour l'édition en masse, sa source — sur la
> parcelle passée en continuité, sans erreur. L'édition en masse de la v3.13,
> qui verrouille ses parcelles au fil de ses écritures, dans un autre ordre,
> peut aussi s'interbloquer avec la bascule, comme « Retirer du site » et la
> suppression du site de la v3.13, qui retirent les liaisons d'une parcelle
> avant de toucher la parcelle elle-même.

### Modifier des parcelles du site (`pu_maj_parcelle`, `pu_maj_perimetre`, `apply_bulk_update`)

Depuis le pied de carte, « ✏️ Modifier les infos (N) » (`site_sel_modifier`),
sur les éléments du site sélectionnés — tous cadastraux, ou tous dessinés : la
sélection est d'une seule nature. Elle est relue au clic ; une erreur de la
base est dite comme telle (« Vérification impossible »), et non plus prise pour
une sélection sans parcelle.

**Un seul élément** — sa fiche, pré-remplie, qui ne s'ouvre que si tout a pu
être lu : parcelle cadastrale (`pu_maj_parcelle`), ou périmètre dessiné
(`pu_maj_perimetre` : échelle de numérisation, source géométrique et contrats).
En **une transaction** :

1. `parcelles` — les attributs de la fiche, si l'élément est encore du site : retiré ou basculé en continuité depuis l'ouverture de la fiche, rien n'est écrit. La ligne reste verrouillée jusqu'à la fin de la transaction.
2. `parcelles_sources_geom` — purge puis pose, en deux ordres. **Jamais en CTE** : l'index d'unicité verrait encore l'ancienne ligne et l'insertion serait avalée.
3. `contrats_foncier_parcelles` et `contrats_agricoles_parcelles` — **seule la liaison affichée** est remplacée, les autres ne sont pas touchées.

Un échec laisse la fiche ouverte et dit que rien n'a été enregistré. Puis, la
transaction validée : sélection vidée, déclencheur global incrémenté.

> Jusqu'à la v3.13, trois écritures séparées : l'échec de la première était
> annoncé comme un succès, celui des suivantes laissait la première écrite, et
> une parcelle basculée en continuité entre-temps recevait quand même sa source
> et son contrat.

**Plusieurs parcelles cadastrales** — l'édition en masse ; un champ laissé sur
« — ne pas modifier — » est ignoré. Plusieurs périmètres dessinés n'ouvrent
aucun formulaire : ils se modifient un par un. « Appliquer » relit la
sélection — une erreur de la base, ou plus aucune parcelle cadastrale du site,
est dite, formulaire ouvert —, puis, en **une transaction**
(`parcelles_bulk_apply`, dans `helpers.R`) :

1. `parcelles_base` — les parcelles sont verrouillées jusqu'à la fin, si elles sont encore du site : une seule retirée ou basculée en continuité depuis la relecture, et rien n'est écrit ; le message nomme ces parcelles (cinq au plus, puis « … ») et invite à rouvrir « Modifier les infos », qui ne reprendra que celles encore du site (s'il n'en reste qu'une, c'est sa fiche qui s'ouvre) — ou, s'il n'en reste aucune, à vider la sélection. Une modification, une bascule, un retrait, une suppression du site ou un enregistrement des parcelles d'un contrat, déjà engagé sur l'une d'elles, est attendu ; l'insertion d'une ligne qui s'y rattache (liaison, lien d'action…), non.
2. `parcelles` — les champs choisis.
3. `parcelles_sources_geom` — purge puis pose, pour tout le lot.
4. `contrats_foncier_parcelles` et `contrats_agricoles_parcelles` — les liaisons vers un contrat **actif** sont retirées, puis le contrat choisi est posé ; « ❌ Retirer tout contrat » s'arrête au retrait. Les liaisons vers un contrat en élaboration, suspendu, terminé ou résilié restent.

Un échec de l'écriture annule tout et le dit (« Modification impossible »),
mais ferme le formulaire : l'indicateur d'attente l'a remplacé. Puis, la
transaction validée : sélection vidée, déclencheur global incrémenté.

Pendant l'édition, ses parcelles ne peuvent être ni modifiées, ni basculées, ni
retirées. Une bascule de l'une d'elles l'attend, puis revérifie sa règle,
liaisons posées par l'édition comprises : si l'édition a posé un contrat
foncier qui n'est pas en cours d'élaboration (un contrat actif, le plus
souvent), la bascule est refusée (« Bascule impossible »), et ce qu'a écrit
l'édition reste ; sinon, elle retire aussi les liaisons que l'édition vient de
poser. La fiche d'un élément, l'enregistrement des parcelles d'un contrat, ou
une autre édition en masse, qui en retient une, l'attend, puis passe.
« Retirer du site » ou la suppression du site, lancés pendant l'édition,
l'attendent, puis retirent aussi ce qu'elle a posé.

L'enregistrement des parcelles d'un contrat retire, sans les verrouiller, les
liaisons des parcelles que sa fenêtre désélectionne (cas rare : deux parcelles
au moins, portant son contrat actif). S'il croise l'édition au même instant,
depuis l'autre instance, les deux peuvent s'interbloquer : PostgreSQL annule
alors l'un des deux, sans rien laisser à moitié. Une édition annulée dit
qu'une autre modification avait lieu, et invite à réessayer.

> Face à la bascule de la v3.13 (celle de la prod, jusqu'à la prochaine
> release), qui retire les liaisons avant de toucher la parcelle, le verrou ne
> suffit pas. Déjà en train de basculer la parcelle, elle fait refuser
> l'édition comme une autre ; mais si elle n'a encore retiré que les liaisons,
> ou démarre pendant l'édition, la parcelle peut finir en continuité avec le
> contrat que l'édition vient de poser, sans erreur — ou les deux
> s'interbloquent. « Retirer du site » et la suppression du site de la v3.13,
> qui retirent eux aussi les liaisons avant de toucher la parcelle, peuvent
> s'interbloquer avec l'édition.
>
> L'édition en masse de la prod (v3.13) ne verrouille ses parcelles qu'au fil
> de ses écritures, dans un autre ordre : elle peut s'interbloquer avec celle
> du test. Quand elle ne change que le contrat ou la source, elle ne prend même
> sur elles qu'un verrou de clé, compatible avec celui de l'édition du test
> (comme l'enregistrement des parcelles d'un contrat de la v3.13) : rien ne les
> fait alors passer l'une après l'autre, chacune peut ne pas voir les liaisons
> que l'autre pose, et une parcelle peut finir avec deux contrats actifs du
> même type, ou deux sources.

> Jusqu'à la v3.13, les parcelles n'étaient ni revérifiées dans la
> transaction, ni verrouillées d'emblée (seulement au fil des écritures) : une
> parcelle basculée en continuité pendant l'édition recevait quand même la
> source et le contrat choisis. Une parcelle retirée du site faisait échouer
> l'écriture d'un contrat sur une erreur brute de clé étrangère ; sans contrat,
> elle était ignorée, mais comptée dans « N parcelle(s) mise(s) à jour ». Et
> deux éditions en masse des mêmes parcelles, croisées depuis les deux
> instances, pouvaient leur laisser deux contrats actifs du même type.

### Retirer des parcelles du site (`confirm_delete_bbox_site`)

Depuis le pied de carte, « 🗑 Retirer du site (N) » (`site_sel_retirer`), sur
les parcelles du site sélectionnées, cadastrales ou dessinées. Confirmation
obligatoire, qui fige la sélection : elle compte les éléments, dit que leurs
liaisons de contrats partent, combien d'actions perdent un lien, et nomme
celles qui seront supprimées. En **une transaction** :

1. `parcelles_base` — les parcelles encore du site sont verrouillées jusqu'à la fin, avant tout autre ordre. Une écriture déjà engagée sur l'une d'elles est attendue : bascule, fiche d'un élément, édition en masse, enregistrement des parcelles d'un contrat, suppression du site, autre retrait. L'insertion d'une ligne qui s'y rattache (lien d'action…), non.
2. `animation_parcelles`, puis les actions restées sans aucune parcelle, avec leurs documents — même règle, et même plafond fixé par la confirmation, que pour un secteur : voir **Retirer des parcelles** plus haut.
3. `contrats_foncier_parcelles`, `contrats_agricoles_parcelles`, `parcelles_protection`, `parcelles_sources_geom`.
4. `perimetre_parcellaire_manuel` — le polygone des parcelles dessinées.
5. `parcelles_base`.

Une parcelle retirée ou basculée en continuité avant le clic est ignorée. Une
écriture attendue à l'étape 1 qui en retire une ou la bascule fait refuser le
retrait, sans rien laisser à moitié ; ce que les autres ont posé part avec les
parcelles. Lancés pendant le retrait, ces gestes l'attendent à leur tour. Un
lien posé sur l'une d'elles pendant le retrait (enregistrement des parcelles
d'une action…) part avec elle s'il est validé avant que le retrait n'ait
retiré les liens de sa table ; posé après, ou pas encore validé à ce
moment-là, il fait échouer le retrait sur la clé étrangère, avec le message
brut de PostgreSQL : rien n'est retiré. Face aux gestes qui retirent des
liens sans verrouiller d'abord la parcelle (suppression d'une action…), un
interblocage reste possible : un retrait annulé dit qu'une autre modification
avait lieu, et invite à réessayer. Les contrats restent, même sans plus aucune
parcelle. Un échec laisse la confirmation ouverte. Puis, la transaction validée :
fichiers des actions supprimées effacés du disque, cache des coordonnées
invalidé, déclencheur global incrémenté.

> Jusqu'à la v3.13, les actions restaient, même sans plus aucune parcelle.
>
> Jusqu'à la v3.13, les liens partaient avant que les parcelles soient
> tenues : face à la bascule, à la fiche, à l'édition en masse ou à
> l'enregistrement des parcelles d'un contrat, au même instant, depuis l'autre
> instance, le retrait pouvait s'interbloquer avec eux, et affichait alors
> l'erreur brute. Le retrait de la prod (v3.13) le fait encore, jusqu'à la
> prochaine release ; il peut aussi s'interbloquer avec celui du test.

---

## Contrat

### Créer un contrat (`create_contrat_save`)

En **une transaction** : `contrats_fonciers` ou `contrats_agricoles`, puis
`contrats_acteurs_fonciers` ou `contrats_agriculteurs` pour les acteurs liés.

> Un contrat agricole **actif** doit porter au moins un acteur : contrôlé avant
> écriture.

### Modifier un contrat (`update_contrat`)

En **une transaction** : la fiche, puis réécriture complète des liaisons
d'acteurs — suppression puis insertion.

### Rattacher des parcelles depuis la carte (`save_links`)

La carte de la fenêtre est chargée à son ouverture. La fenêtre ne s'ouvre pas
si la base renvoie une erreur (le message la donne), ni si, depuis l'affichage
de la liste, le contrat a été supprimé ou a perdu toutes ses parcelles de site :
un message le dit, et la liste est rechargée. « 💾 Enregistrer la sélection »
écrit, en **une transaction** :

1. `parcelles_base` — les parcelles retenues sont verrouillées jusqu'à la fin (verrou partagé), si elles sont encore rattachées à leur site : une seule retirée ou basculée en continuité depuis l'ouverture de la fenêtre, et rien n'est écrit ; le message nomme ces parcelles (cinq au plus, puis « … ») et invite à les désélectionner — s'il n'y en a pas plus de cinq —, ou à fermer la fenêtre puis à la rouvrir. Une modification ou une suppression déjà engagée de l'une d'elles est attendue ; l'insertion d'une ligne qui s'y rattache, non.
2. Suppression des liaisons **de ce contrat** sur les sites que l'utilisateur peut éditer. Les autres sites ne sont pas touchés.
3. Insertion des liaisons retenues, en `ON CONFLICT DO NOTHING`.

La désélection d'une parcelle est donc prise en compte par la deuxième étape.
Un échec laisse la fenêtre ouverte.

Pendant l'enregistrement, les parcelles retenues ne peuvent être ni modifiées
ni supprimées : une bascule de l'une d'elles l'attend, puis revérifie sa
règle. Si ce contrat est un contrat foncier qui n'est pas en cours
d'élaboration, elle est refusée (« Bascule impossible »), et les liaisons qu'il
vient de poser restent ; sinon (contrat foncier en cours d'élaboration, contrat
agricole), elle les retire aussi. Une édition en masse qui en retient une
l'attend, puis passe. « Retirer du site » ou la suppression du site, lancés
pendant l'enregistrement, l'attendent, puis retirent aussi les liaisons qu'il
vient de poser.

Une bascule, une édition en masse, « Retirer du site » ou la suppression du
site, sur des parcelles que la fenêtre désélectionne, retirent leurs liaisons
dans un ordre qui peut différer de celui de l'enregistrement (cas rare : deux
parcelles au moins ; pour l'édition en masse, le contrat doit être actif). Si
l'un de ces gestes croise l'enregistrement au même instant, depuis l'autre
instance, les deux peuvent s'interbloquer : PostgreSQL annule alors l'un des
deux, sans rien laisser à moitié. Un enregistrement annulé dit qu'une autre
modification avait lieu, et invite à réessayer ; les quatre autres gestes, s'ils
sont annulés, le disent aussi.

> Face à la bascule de la v3.13 (celle de la prod, jusqu'à la prochaine
> release), qui retire les liaisons avant de toucher la parcelle, le verrou ne
> suffit pas. Validée avant l'enregistrement, ou déjà en train de basculer la
> parcelle, elle le fait refuser comme une autre ; mais si elle n'a encore
> retiré que les liaisons, ou démarre pendant l'enregistrement, la parcelle
> peut finir en continuité avec le contrat qu'il vient de poser, sans erreur —
> ou les deux s'interbloquent. « Retirer du site » et la suppression du site de
> la v3.13, qui retirent eux aussi les liaisons avant de toucher la parcelle,
> peuvent s'interbloquer avec l'enregistrement.
>
> L'édition en masse de la prod (v3.13), elle, ne verrouille ses parcelles
> qu'au fil de ses écritures, dans un autre ordre : elle peut s'interbloquer
> avec l'enregistrement. Quand elle ne change aucun attribut, elle ne prend
> même sur elles qu'un verrou de clé, compatible avec le sien : les deux
> écritures peuvent alors se croiser sans se voir.

> Jusqu'à la v3.13, les parcelles retenues n'étaient pas revérifiées : une
> parcelle basculée en continuité depuis l'ouverture de la fenêtre recevait
> quand même le contrat, et une parcelle retirée du site faisait échouer
> l'enregistrement sur une erreur brute de clé étrangère. Et l'ouverture de la
> fenêtre d'un contrat supprimé, ou qui n'avait plus aucune parcelle de site,
> fermait la session. Une erreur de la base à l'ouverture la fermait aussi
> (lecture des sites ou de la carte), ou ouvrait la fenêtre avec une sélection
> vide (lecture des parcelles du contrat) : l'enregistrer retirait alors au
> contrat ses parcelles des sites modifiables, sous « Liaisons parcelles
> enregistrées ».

> **Une parcelle ne peut porter qu'un contrat actif par type.** Le clic et le
> rectangle refusent une parcelle déjà engagée, en nommant le contrat qui la
> détient. Retirer une parcelle de la sélection reste toujours possible.
> L'enregistrement, lui, ne revérifie pas la règle : si, depuis l'ouverture de
> la fenêtre, une édition en masse ou une fiche a donné un autre contrat actif
> à une parcelle retenue, il lui repose quand même le sien — et, s'il est actif
> lui aussi, la parcelle finit avec deux contrats actifs du même type.

### Supprimer un contrat (`delete_contrat_confirm`)

Confirmation obligatoire, annonçant le nombre de parcelles et d'acteurs liés.
En **une transaction** : les liaisons de parcelles, les liaisons d'acteurs,
puis le contrat.

> Les parcelles concernées se retrouvent **sans contrat**.

---

## Action — foncière, agricole, partenariat, veille-surveillance site, travaux de restauration

Toutes les actions sont dans `animations`, quel que soit leur domaine
(`domaine_animation_id`, dictionnaire `dico_domaine_animation`, Foncière par
défaut), avec leurs liaisons `animation_parcelles`, `animation_utilisateurs`,
`animation_acteurs` et leurs documents `docs_animations`. Ces tables ont réuni
les familles `animation_fonciere*` et `animation_contrat_agricole*`
(`scripts/migration_fusion_animations.sql`), numéros d'action et de document
gardés. Les documents des actions agricoles d'avant la fusion sont restés dans
leurs dossiers `animation_A_<n°>` : leur url le dit. Les nouveaux vont dans
`animation_F_<n°>`, quel que soit le domaine.

### Créer une action (`af_create`)

En **une transaction** : `animations` avec son `domaine_animation_id`, puis
les liaisons de parcelles, d'acteurs et d'utilisateurs. La pièce jointe éventuelle
est enregistrée dans la foulée, une fois l'action dotée d'un id.

### Modifier une action (`af_save`)

En **une transaction** : la fiche, domaine compris, puis réécriture complète
des liaisons d'utilisateurs et d'acteurs — suppression puis insertion.

### Supprimer une action (`af_delete_confirm`)

Confirmation obligatoire, annonçant le domaine et le nombre de documents
joints.

1. En **une transaction** : les lignes des documents, les liaisons de
   parcelles, d'utilisateurs et d'acteurs, puis l'action.
2. Une fois la transaction validée, **les fichiers joints sont effacés du
   disque**, un par un, jamais le dossier.

> Un échec annule toute la transaction, et aucun fichier n'est touché.

Une action est aussi supprimée hors de cet onglet, avec ses documents, quand
elle perd sa dernière parcelle : à la suppression d'un site ou d'un secteur
(`supprimer_site_complet()`), et au retrait de parcelles d'un site, de sa
continuité ou d'un secteur (`retirer_actions_parcelles()`, qui y ajoute le
plafond fixé par la confirmation). Les deux passent par
`supprimer_actions_sans_parcelle()`, helpers.R.

---

## Document de gestion

### Créer (`create_doc_save`), modifier (`update_doc`)

En **une transaction** : `doc_gestion`, `docs_gestion_sites` pour les sites
rattachés, `doc_evaluation_doc_gestion` et `validation_cs` le cas échéant. Le
fichier est copié sur le serveur avant l'écriture ; **si l'insertion échoue, il
est retiré du disque**.

> Le type de fichier est contrôlé **côté serveur** avant toute écriture.

### Supprimer (`delete_doc_confirm`)

Confirmation obligatoire, annonçant le nombre de sites rattachés et de fichiers
concernés. La transaction purge `validation_cs`,
`doc_evaluation_doc_gestion`, `docs_gestion_sites` puis `doc_gestion` — et
**les fichiers ne sont effacés du disque qu'après** le succès de la
transaction.

---

## Acteur

### Créer (`save_acteur`), modifier (`update_acteur`)

`dico_acteurs_fonciers_agricoles`, puis rafraîchissement de la liste partagée.

> Déduplication par `(type_acteur_id, nom, prénom, adresse)`, normalisés sans
> accents ni casse. **`nom_entite` n'entre pas dans la clé.**

### Supprimer (`delete_acteur_confirm`)

Confirmation obligatoire, qui distingue deux comportements :

| Liaison | Effet |
|---|---|
| `contrats_acteurs_fonciers`, `contrats_agriculteurs` | `NO ACTION` — **la base refuse la suppression** |
| `animation_acteurs` | `CASCADE` — les liaisons **partent silencieusement** |

Le refus est signalé explicitement.

---

## Utilisateur

### Créer (`save_user`)

`dico_utilisateur`.

### Modifier (`update_user`)

En **une transaction** : `dico_utilisateur`, et **si le compte passe à
inactif**, clôture de ses rôles — `responsable_sites`, `conservateur_benevole`
et `animateur_sites` sont passés à `actif = FALSE`.

### Supprimer (`delete_user`)

En **une transaction** : `responsable_sites`, `conservateur_benevole`, puis
`dico_utilisateur`.

> **La suppression échoue le plus souvent, et c'est normal.** Dix-sept clés
> étrangères pointent vers `dico_utilisateur`, dont quinze en `NO ACTION` : le
> helper n'en purge que deux. Bloquent notamment `animateur_sites` (16 des 60
> utilisateurs y figurent), `connexion_log` (7 utilisateurs, et toute
> connexion y laisse une trace définitive) et une douzaine de tables du schéma
> `si`, qui appartient à **une autre application**. Seule
> `animation_utilisateurs` est en `CASCADE`.
>
> En pratique, **désactiver** un utilisateur est le geste prévu : la
> modification clôt ses rôles et conserve son historique.

---

## Points à connaître

- **Le déclencheur global est grossier.** Une écriture de parcelle sur un site
  relance le chargement complet des parcelles dans Sites, Parcelles et
  Activité, y compris sur les onglets masqués.
- **Les tables de liaison de contrats n'ont pas de trigger d'audit.** Une
  modification y est intraçable.
- **La règle « un contrat actif par type et par parcelle » n'est pas contrainte
  en base** : un index unique ne peut pas lire le statut dans une autre table.
  Elle est gardée dans l'interface, sur la carte d'association uniquement.
- **`parcelles` est une vue de compatibilité** au-dessus de `parcelles_base` ;
  les deux noms apparaissent dans le code.
