const API_BASE_URL = "http://localhost:8080";

const elements = {
  usernameInput: document.querySelector("#username"),
  connectBtn: document.querySelector("#connectBtn"),
  connectionStatus: document.querySelector("#connectionStatus"),
  streamMeta: document.querySelector("#streamMeta"),
  userList: document.querySelector("#userList"),
  userCount: document.querySelector("#userCount"),
  chatContainer: document.querySelector("#chatContainer"),
  messageForm: document.querySelector("#messageForm"),
  messageInput: document.querySelector("#messageInput"),
  sendBtn: document.querySelector("#sendBtn"),
  toast: document.querySelector("#toast"),
  messageTemplate: document.querySelector("#messageTemplate"),
  userTemplate: document.querySelector("#userTemplate"),
};

const state = {
  userName: "",
  isConnected: false,
  users: new Set(),
  stream: null,
};

function showToast(text) {
  elements.toast.textContent = text;
  elements.toast.classList.add("visible");

  window.setTimeout(() => {
    elements.toast.classList.remove("visible");
  }, 2200);
}

function formatTime(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) {
    return "now";
  }

  return date.toLocaleTimeString([], {
    hour: "2-digit",
    minute: "2-digit",
  });
}

function updateConnectionUi(mode, text) {
  elements.connectionStatus.classList.remove(
    "offline",
    "online",
    "reconnecting",
  );
  elements.connectionStatus.classList.add(mode);
  elements.connectionStatus.textContent = text;
  elements.streamMeta.textContent = text;

  const shouldDisableComposer = !state.isConnected;
  elements.messageInput.disabled = shouldDisableComposer;
  elements.sendBtn.disabled = shouldDisableComposer;
}

function updateUsersUi() {
  const userNames = Array.from(state.users).sort((a, b) => a.localeCompare(b));

  elements.userList.innerHTML = "";
  userNames.forEach((name) => {
    const node =
      elements.userTemplate.content.firstElementChild.cloneNode(true);
    node.textContent = name;
    if (name === state.userName) {
      node.classList.add("own-user");
    }
    elements.userList.appendChild(node);
  });

  elements.userCount.textContent = String(userNames.length);
}

function appendMessage({
  sender,
  message,
  createdAt,
  own = false,
  system = false,
}) {
  const node =
    elements.messageTemplate.content.firstElementChild.cloneNode(true);

  node.classList.toggle("own", own);
  node.classList.toggle("system", system);

  const senderEl = node.querySelector(".message-sender");
  const timeEl = node.querySelector(".message-time");
  const contentEl = node.querySelector(".message-content");

  senderEl.textContent = sender;
  timeEl.textContent = formatTime(createdAt);
  contentEl.textContent = message;

  elements.chatContainer.appendChild(node);
  elements.chatContainer.scrollTop = elements.chatContainer.scrollHeight;
}

function closeStream() {
  if (state.stream) {
    state.stream.close();
    state.stream = null;
  }
}

function connectToStream() {
  const userName = elements.usernameInput.value.trim();
  if (userName.length < 2) {
    showToast("Please enter at least 2 characters as your name.");
    elements.usernameInput.focus();
    return;
  }

  state.userName = userName;
  state.users.add(userName);
  updateUsersUi();

  closeStream();
  state.isConnected = false;
  updateConnectionUi("reconnecting", "Connecting stream...");

  const streamUrl = `${API_BASE_URL}/api/sse?user=${encodeURIComponent(userName)}`;
  const stream = new EventSource(streamUrl);
  state.stream = stream;

  stream.addEventListener("connected", (event) => {
    state.isConnected = true;
    updateConnectionUi("online", `Connected as ${userName}`);

    const payload = safeJsonParse(event.data);
    const connectedAt = payload?.connectedAt || new Date().toISOString();

    appendMessage({
      sender: "System",
      message: `You are connected as ${userName}.`,
      createdAt: connectedAt,
      system: true,
    });
  });

  stream.addEventListener("message", (event) => {
    const payload = safeJsonParse(event.data);
    if (!payload) {
      return;
    }

    if (typeof payload.sender === "string") {
      state.users.add(payload.sender);
      updateUsersUi();
    }

    appendMessage({
      sender: payload.sender || "Unknown",
      message: payload.message || "",
      createdAt: payload.createdAt || new Date().toISOString(),
      own: payload.sender === state.userName,
    });
  });

  stream.onerror = () => {
    state.isConnected = false;
    updateConnectionUi("reconnecting", "Connection lost. Reconnecting...");
  };
}

function safeJsonParse(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

async function sendMessage(text) {
  const payload = {
    sender: state.userName,
    message: text,
  };

  const response = await fetch(`${API_BASE_URL}/api/messages`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify(payload),
  });

  if (!response.ok) {
    throw new Error(`Send failed (${response.status})`);
  }

  return response.json();
}

elements.connectBtn.addEventListener("click", connectToStream);

elements.usernameInput.addEventListener("keydown", (event) => {
  if (event.key === "Enter") {
    event.preventDefault();
    connectToStream();
  }
});

elements.sendBtn.addEventListener("click", async (event) => {
  event.preventDefault();
  event.stopPropagation();

  const message = elements.messageInput.value.trim();
  if (!message) {
    return;
  }

  if (!state.isConnected || !state.userName) {
    showToast("Connect first before sending messages.");
    return;
  }

  elements.sendBtn.disabled = true;

  try {
    const data = await sendMessage(message);
    // console.log(JSON.stringify(data));
    elements.messageInput.value = "";
    elements.messageInput.focus();
  } catch (error) {
    showToast(error instanceof Error ? error.message : "Send failed.");
  } finally {
    elements.sendBtn.disabled = !state.isConnected;
  }
});

updateConnectionUi("offline", "Offline");
appendMessage({
  sender: "System",
  message: "Enter your name and click Connect to join the stream.",
  createdAt: new Date().toISOString(),
  system: true,
});
