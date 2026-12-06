# administrative commands to free up storage space by removing unused files 
# https://github.com/langgenius/dify/pull/18835
# https://docs.dify.ai/en/self-host/troubleshooting/storage-and-migration#data-cleanup

# Clean database records
# Use -f flag to skip confirmation
docker exec -it docker-api-1 flask clear-orphaned-file-records -f

# Delete orphaned files from storage
# Use -f flag to skip confirmation
docker exec -it docker-api-1 flask remove-orphaned-files-on-storage-f

# Delete logs older than 30 days
docker exec -it docker-api-1 flask clear-free-plan-tenant-expired-logs \
  --days 30 \
  --batch 100 \
  --tenant_ids 136aac1e-af2b-4b74-a481-2aeb5408c41