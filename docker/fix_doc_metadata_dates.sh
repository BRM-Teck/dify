#!/usr/bin/env bash
set -euo pipefail

# Convertit les valeurs de metadata au format texte "YYYY-MM-DD" (ex: "2014-03-13")
# en timestamp Unix numerique (secondes, minuit UTC) dans documents.doc_metadata,
# pour toutes les cles concernees (created, "Date de publication", etc.) et tous
# les datasets. C'est ce qui fait planter les filtres de recuperation de
# connaissances avec "invalid input syntax for type double precision".
#
# Usage:
#   ./fix_doc_metadata_dates.sh            # dry-run: affiche uniquement l'ampleur du probleme
#   ./fix_doc_metadata_dates.sh --apply    # sauvegarde puis applique la correction

APPLY=0
if [[ "${1:-}" == "--apply" ]]; then
  APPLY=1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="$SCRIPT_DIR/docker-compose.yaml"
PSQL=(docker compose -f "$COMPOSE_FILE" exec -T db_postgres psql -U postgres -d dify -v ON_ERROR_STOP=1)

DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'

echo "== Apercu des documents concernes (par dataset) =="
"${PSQL[@]}" -c "
SELECT ds.name AS dataset_name, count(DISTINCT d.id) AS nb_docs
FROM documents d
JOIN datasets ds ON ds.id = d.dataset_id, jsonb_each_text(d.doc_metadata) kv
WHERE jsonb_typeof(d.doc_metadata) = 'object'
  AND kv.value ~ '$DATE_RE'
GROUP BY ds.name
ORDER BY nb_docs DESC;
"

if [[ $APPLY -eq 0 ]]; then
  echo
  echo "Dry-run uniquement, aucune ecriture. Relancer avec --apply pour sauvegarder puis corriger."
  exit 0
fi

BACKUP_TABLE="documents_doc_metadata_backup_$(date +%Y%m%d_%H%M%S)"
echo "== Sauvegarde des valeurs originales dans $BACKUP_TABLE =="
"${PSQL[@]}" -c "
CREATE TABLE $BACKUP_TABLE AS
SELECT d.id, d.doc_metadata, now() AS backed_up_at
FROM documents d
WHERE jsonb_typeof(d.doc_metadata) = 'object'
  AND EXISTS (
    SELECT 1 FROM jsonb_each_text(d.doc_metadata) kv
    WHERE kv.value ~ '$DATE_RE'
  );
"
"${PSQL[@]}" -c "SELECT count(*) AS nb_lignes_sauvegardees FROM $BACKUP_TABLE;"

echo "== Correction =="
"${PSQL[@]}" -c "
WITH affected AS (
  SELECT DISTINCT d.id
  FROM documents d, jsonb_each_text(d.doc_metadata) kv
  WHERE jsonb_typeof(d.doc_metadata) = 'object'
    AND kv.value ~ '$DATE_RE'
),
rebuilt AS (
  SELECT a.id,
         jsonb_object_agg(
           kv.key,
           CASE
             WHEN jsonb_typeof(kv.value) = 'string'
                  AND (kv.value #>> '{}') ~ '$DATE_RE'
             THEN to_jsonb(EXTRACT(EPOCH FROM ((kv.value #>> '{}'))::date)::bigint)
             ELSE kv.value
           END
         ) AS new_metadata
  FROM affected a
  JOIN documents d ON d.id = a.id
  CROSS JOIN LATERAL jsonb_each(d.doc_metadata) kv
  GROUP BY a.id
)
UPDATE documents d
SET doc_metadata = rebuilt.new_metadata
FROM rebuilt
WHERE d.id = rebuilt.id;
"

echo "== Verification post-correction (doit afficher 0) =="
"${PSQL[@]}" -c "
SELECT count(*) AS restant_incorrect
FROM documents d, jsonb_each_text(d.doc_metadata) kv
WHERE jsonb_typeof(d.doc_metadata) = 'object'
  AND kv.value ~ '$DATE_RE';
"

echo
echo "Termine. Table de sauvegarde: $BACKUP_TABLE"
echo "Pour annuler (rollback):"
echo "  UPDATE documents d SET doc_metadata = b.doc_metadata FROM $BACKUP_TABLE b WHERE d.id = b.id;"
