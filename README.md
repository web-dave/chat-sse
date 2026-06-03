# PHP Chat Backend (REST + SSE)

Simple chat backend in PHP:

- `POST /api/messages`: accepts new chat messages via REST.
- `GET /api/sse?user=<name>`: registers a client and streams new messages via Server-Sent Events.

## Start server

```bash
PHP_CLI_SERVER_WORKERS=4 php -S localhost:8080 index.php
```

> **Important:** The PHP built-in server is single-threaded by default.
> Every open SSE connection occupies one worker, so without multiple workers
> any subsequent POST request will hang as "pending".
> `PHP_CLI_SERVER_WORKERS` (available since PHP 7.4) spawns parallel workers.

## Publish a message

```bash
curl -X POST http://localhost:8080/api/messages \
  -H "Content-Type: application/json" \
  -d '{"sender":"alice","message":"Hallo zusammen"}'
```

## Listen for messages (SSE)

```bash
curl -N "http://localhost:8080/api/sse?user=bob"
```

Open this command in multiple terminals for multiple users.
Every new message posted to `POST /api/messages` is sent to all currently connected SSE clients.

## Message format

REST input:

```json
{
  "sender": "alice",
  "message": "Hallo zusammen"
}
```

SSE `message` event payload:

```json
{
  "id": 1748772092123123,
  "sender": "alice",
  "message": "Hallo zusammen",
  "createdAt": "2026-06-01T10:21:32+00:00"
}
```

## Notes

- Storage is file-based (`data/messages.ndjson`) for simplicity.
- For production use, replace file storage with Redis/PostgreSQL and add authentication.

## Tests

Run baseline integration test:

```bash
./tests/integration.sh
```

Run real parallel E2E test with two separate PHP processes:

```bash
./tests/e2e_parallel.sh
```

The parallel test opens SSE on one server process and posts a message via another process.
It verifies that the SSE client receives the newly posted message.

Run reconnect E2E test with Last-Event-ID resume semantics:

```bash
./tests/e2e_reconnect.sh
```

The reconnect test sends one message, reconnects with `Last-Event-ID`,
then verifies old messages are not replayed while new ones are delivered.

Run reconnect E2E test with `lastEventId` query parameter:

```bash
./tests/e2e_reconnect_query.sh
```

This test validates resume semantics when event offset is passed in the URL query.

Run all tests at once:

```bash
./tests/run_all.sh
```
