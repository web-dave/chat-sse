<?php
declare(strict_types=1);

const DATA_DIR = __DIR__ . '/data';
const MESSAGE_FILE = DATA_DIR . '/messages.ndjson';

bootstrapStorage();

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$path = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';

if ($method === 'OPTIONS') {
    sendCorsHeaders();
    http_response_code(204);
    exit;
}

if ($method === 'POST' && $path === '/api/messages') {
    handlePublishMessage();
    exit;
}

if ($method === 'GET' && $path === '/api/sse') {
    handleSseStream();
    exit;
}

sendJson([
    'error' => 'Not found',
    'availableEndpoints' => [
        'POST /api/messages',
        'GET /api/sse?user=alice'
    ]
], 404);

function bootstrapStorage(): void
{
    if (!is_dir(DATA_DIR)) {
        mkdir(DATA_DIR, 0777, true);
    }

    if (!file_exists(MESSAGE_FILE)) {
        touch(MESSAGE_FILE);
    }
}

function handlePublishMessage(): void
{
    sendCorsHeaders();

    $rawBody = file_get_contents('php://input');
    $payload = json_decode($rawBody ?: '', true);

    if (!is_array($payload)) {
        sendJson(['error' => 'Body must be valid JSON.'], 400);
        return;
    }

    $sender = trim((string)($payload['sender'] ?? ''));
    $message = trim((string)($payload['message'] ?? ''));

    if ($sender === '' || $message === '') {
        sendJson(['error' => 'Both "sender" and "message" are required.'], 400);
        return;
    }

    $record = [
        'id' => generateMessageId(),
        'sender' => $sender,
        'message' => $message,
        'createdAt' => gmdate('c')
    ];

    appendMessage($record);

    sendJson(['status' => 'ok', 'message' => $record], 201);
}

function handleSseStream(): void
{
    sendCorsHeaders();

    $user = trim((string)($_GET['user'] ?? ''));
    if ($user === '') {
        sendJson(['error' => 'Query parameter "user" is required for SSE registration.'], 400);
        return;
    }

    @ini_set('output_buffering', 'off');
    @ini_set('zlib.output_compression', '0');
    @ini_set('max_execution_time', '0');

    while (ob_get_level() > 0) {
        ob_end_flush();
    }

    set_time_limit(0);

    header('Content-Type: text/event-stream');
    header('Cache-Control: no-cache, no-transform');
    header('Connection: keep-alive');
    header('X-Accel-Buffering: no');

    $lastEventIdHeader = $_SERVER['HTTP_LAST_EVENT_ID'] ?? '';
    $lastEventIdQuery = $_GET['lastEventId'] ?? '';
    $lastEventId = max((int)$lastEventIdHeader, (int)$lastEventIdQuery);
    $lastHeartbeatAt = time();

    sendSseEvent('connected', [
        'user' => $user,
        'connectedAt' => gmdate('c')
    ]);

    while (!connection_aborted()) {
        $messages = readMessagesAfter($lastEventId);

        foreach ($messages as $msg) {
            $lastEventId = max($lastEventId, (int)$msg['id']);
            sendSseEvent('message', $msg, (string)$msg['id']);
        }

        if (time() - $lastHeartbeatAt >= 15) {
            echo ': heartbeat ' . gmdate('c') . "\n\n";
            flushOutput();
            $lastHeartbeatAt = time();
        }

        usleep(500000);
    }
}

function appendMessage(array $record): void
{
    $fp = fopen(MESSAGE_FILE, 'ab');
    if ($fp === false) {
        sendJson(['error' => 'Could not open message storage.'], 500);
        return;
    }

    if (!flock($fp, LOCK_EX)) {
        fclose($fp);
        sendJson(['error' => 'Could not lock message storage.'], 500);
        return;
    }

    fwrite($fp, json_encode($record, JSON_UNESCAPED_SLASHES) . PHP_EOL);
    fflush($fp);
    flock($fp, LOCK_UN);
    fclose($fp);
}

function readMessagesAfter(int $lastId): array
{
    $messages = [];
    $fp = fopen(MESSAGE_FILE, 'rb');

    if ($fp === false) {
        return $messages;
    }

    if (!flock($fp, LOCK_SH)) {
        fclose($fp);
        return $messages;
    }

    while (($line = fgets($fp)) !== false) {
        $line = trim($line);
        if ($line === '') {
            continue;
        }

        $msg = json_decode($line, true);
        if (!is_array($msg) || !isset($msg['id'])) {
            continue;
        }

        if ((int)$msg['id'] > $lastId) {
            $messages[] = $msg;
        }
    }

    flock($fp, LOCK_UN);
    fclose($fp);

    return $messages;
}

function sendSseEvent(string $event, array $data, ?string $id = null): void
{
    if ($id !== null) {
        echo 'id: ' . $id . "\n";
    }

    echo 'event: ' . $event . "\n";
    echo 'data: ' . json_encode($data, JSON_UNESCAPED_SLASHES) . "\n\n";
    flushOutput();
}

function flushOutput(): void
{
    if (function_exists('ob_flush')) {
        @ob_flush();
    }

    flush();
}

function sendJson(array $payload, int $statusCode): void
{
    sendCorsHeaders();
    http_response_code($statusCode);
    header('Content-Type: application/json');
    echo json_encode($payload, JSON_UNESCAPED_SLASHES);
}

function sendCorsHeaders(): void
{
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, Last-Event-ID');
}

function generateMessageId(): int
{
    $milliseconds = (int)round(microtime(true) * 1000);
    return ($milliseconds * 1000) + random_int(0, 999);
}
