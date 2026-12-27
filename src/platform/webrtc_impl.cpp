#include "c_rtc.h"
#include <rtc/rtc.h>

#include <array>
#include <atomic>
#include <condition_variable>
#include <climits>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <stdexcept>
#include <unordered_map>
#include <utility>

namespace {

struct Callbacks {
    HeavenRtcDescriptionCallback description = nullptr;
    HeavenRtcCandidateCallback candidate = nullptr;
    HeavenRtcStateCallback state = nullptr;
    HeavenRtcMessageCallback message = nullptr;
    HeavenRtcErrorCallback error = nullptr;
};

struct PeerContext {
    std::array<uint8_t, HEAVEN_RTC_PEER_ID_SIZE> peer_id{};
    // Sérialise les opérations libdatachannel et la destruction des handles.
    std::mutex handles_mutex;
    int pc = -1;
    int dc = -1;
    std::atomic<bool> data_channel_open{false};
    std::atomic<bool> active{true};
};

std::mutex g_lifecycle_mutex;
std::condition_variable g_lifecycle_cv;
size_t g_active_operations = 0;
bool g_shutting_down = false;

// Empêche rtcCleanup() de chevaucher une opération publique.
class OperationGuard {
public:
    OperationGuard() {
        std::lock_guard<std::mutex> lock(g_lifecycle_mutex);
        if (g_shutting_down) return;
        ++g_active_operations;
        active_ = true;
    }

    ~OperationGuard() {
        if (!active_) return;
        std::lock_guard<std::mutex> lock(g_lifecycle_mutex);
        if (--g_active_operations == 0)
            g_lifecycle_cv.notify_all();
    }

    explicit operator bool() const noexcept { return active_; }

private:
    bool active_ = false;
};

class CallbackGuard {
public:
    CallbackGuard() {
        std::lock_guard<std::mutex> lock(g_lifecycle_mutex);
        if (g_shutting_down) return;
        ++g_active_operations;
        active_ = true;
    }

    ~CallbackGuard() {
        if (!active_) return;
        std::lock_guard<std::mutex> lock(g_lifecycle_mutex);
        if (--g_active_operations == 0)
            g_lifecycle_cv.notify_all();
    }

    explicit operator bool() const noexcept { return active_; }

private:
    bool active_ = false;
};

std::mutex g_mutex;
Callbacks g_callbacks;
std::unordered_map<std::string, std::shared_ptr<PeerContext>> g_peers;
std::unordered_map<int, std::weak_ptr<PeerContext>> g_pc_contexts;
std::unordered_map<int, std::weak_ptr<PeerContext>> g_dc_contexts;

bool g_initialized = false;

// libdatachannel exige un user pointer non nul pour invoquer ses callbacks.
// Ce sentinelle statique n'est jamais déréférencé.
int g_user_pointer_sentinel = 0;

RTCMessageCallback g_legacy_callback = nullptr;

std::string peerKey(const uint8_t *peer_id) {
    return std::string(reinterpret_cast<const char *>(peer_id),
                       HEAVEN_RTC_PEER_ID_SIZE);
}

std::shared_ptr<PeerContext> findPc(int pc) {
    std::lock_guard<std::mutex> lock(g_mutex);
    auto it = g_pc_contexts.find(pc);
    return it == g_pc_contexts.end() ? nullptr : it->second.lock();
}

std::shared_ptr<PeerContext> findDc(int dc) {
    std::lock_guard<std::mutex> lock(g_mutex);
    auto it = g_dc_contexts.find(dc);
    return it == g_dc_contexts.end() ? nullptr : it->second.lock();
}

Callbacks callbacksSnapshot() {
    std::lock_guard<std::mutex> lock(g_mutex);
    return g_callbacks;
}

void reportError(const std::shared_ptr<PeerContext>& ctx,
                 const char *message) noexcept {
    if (!ctx || !ctx->active.load(std::memory_order_acquire)) return;
    try {
        const auto cb = callbacksSnapshot().error;
        if (cb && message) {
            cb(ctx->peer_id.data(),
               reinterpret_cast<const uint8_t *>(message),
               std::strlen(message));
        }
    } catch (...) {
        // Aucune exception ne traverse l'ABI C.
    }
}

bool validBytes(const uint8_t *data, size_t len) {
    return data != nullptr || len == 0;
}

bool makeCString(const uint8_t *data, size_t len, std::string& out,
                 bool allow_empty = false) {
    if (!validBytes(data, len) || (!allow_empty && len == 0)) return false;
    if (len && std::memchr(data, 0, len) != nullptr) return false;
    if (len) out.assign(reinterpret_cast<const char *>(data), len);
    else out.clear();
    return true;
}

void onLocalDescription(int pc, const char *sdp, const char *type,
                        void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findPc(pc);
        if (!ctx || !ctx->active.load(std::memory_order_acquire)) return;
        const auto cb = callbacksSnapshot().description;
        if (!cb || !sdp || !type) return;
        cb(ctx->peer_id.data(),
           reinterpret_cast<const uint8_t *>(sdp), std::strlen(sdp),
           reinterpret_cast<const uint8_t *>(type), std::strlen(type));
    } catch (...) {}
}

void onLocalCandidate(int pc, const char *candidate, const char *mid,
                      void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findPc(pc);
        if (!ctx || !ctx->active.load(std::memory_order_acquire)) return;
        const auto cb = callbacksSnapshot().candidate;
        if (!cb || !candidate) return;
        const char *m = mid ? mid : "";
        cb(ctx->peer_id.data(),
           reinterpret_cast<const uint8_t *>(candidate),
           std::strlen(candidate),
           reinterpret_cast<const uint8_t *>(m), std::strlen(m));
    } catch (...) {}
}

void onPeerState(int pc, rtcState state, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findPc(pc);
        if (!ctx || !ctx->active.load(std::memory_order_acquire)) return;
        const auto cb = callbacksSnapshot().state;
        if (cb) cb(ctx->peer_id.data(), static_cast<int>(state));
    } catch (...) {}
}

void onChannelOpen(int dc, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findDc(dc);
        if (ctx && ctx->active.load(std::memory_order_acquire))
            ctx->data_channel_open.store(true, std::memory_order_release);
    } catch (...) {}
}

void onChannelClosed(int dc, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findDc(dc);
        if (ctx)
            ctx->data_channel_open.store(false, std::memory_order_release);
    } catch (...) {}
}

void onChannelError(int dc, const char *error, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findDc(dc);
        reportError(ctx, error ? error : "libdatachannel DataChannel error");
    } catch (...) {}
}

void onChannelMessage(int dc, const char *data, int size, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findDc(dc);
        if (!ctx || !ctx->active.load(std::memory_order_acquire)) return;
        if (size == INT_MIN) {
            reportError(ctx, "Invalid DataChannel message size");
            return;
        }

        // libdatachannel : taille >= 0 = binaire ;
        // taille négative = texte, avec le NUL inclus dans -size.
        size_t len = size >= 0
            ? static_cast<size_t>(size)
            : static_cast<size_t>(-size - 1);

        if (len && !data) {
            reportError(ctx, "Null DataChannel message buffer");
            return;
        }

        const auto cb = callbacksSnapshot().message;
        if (cb) {
            cb(ctx->peer_id.data(),
               reinterpret_cast<const uint8_t *>(data), len);
        }
    } catch (...) {}
}

// Appelée avec ctx->handles_mutex déjà verrouillé.
int installChannelCallbacksLocked(
    const std::shared_ptr<PeerContext>& ctx, int dc) noexcept {
    bool registered = false;
    try {
        if (!ctx->active.load(std::memory_order_acquire) || dc < 0)
            return -1;

        if (ctx->dc >= 0) {
            return -1;
        }

        {
            std::lock_guard<std::mutex> lock(g_mutex);
            g_dc_contexts[dc] = ctx;
            ctx->dc = dc;
            registered = true;
        }

        rtcSetUserPointer(dc, &g_user_pointer_sentinel);

        if (rtcSetOpenCallback(dc, onChannelOpen) != RTC_ERR_SUCCESS ||
            rtcSetClosedCallback(dc, onChannelClosed) != RTC_ERR_SUCCESS ||
            rtcSetErrorCallback(dc, onChannelError) != RTC_ERR_SUCCESS ||
            rtcSetMessageCallback(dc, onChannelMessage) != RTC_ERR_SUCCESS) {
            throw std::runtime_error("DataChannel callback registration failed");
        }
        return 0;
    } catch (...) {
        if (registered) {
            {
                std::lock_guard<std::mutex> lock(g_mutex);
                g_dc_contexts.erase(dc);
                if (ctx->dc == dc) ctx->dc = -1;
            }
        }
        return -1;
    }
}

int installChannelCallbacks(const std::shared_ptr<PeerContext>& ctx,
                            int dc) noexcept {
    int result = -1;
    try {
        {
            std::lock_guard<std::mutex> lock(ctx->handles_mutex);
            result = installChannelCallbacksLocked(ctx, dc);
        }
    } catch (...) {
        result = -1;
    }

    if (result != 0) {
        // close/delete peuvent déclencher des callbacks synchrones.
        rtcClose(dc);
        rtcDeleteDataChannel(dc);
    }
    return result;
}

void onIncomingDataChannel(int pc, int dc, void *) noexcept {
    CallbackGuard callback;
    if (!callback) return;
    try {
        auto ctx = findPc(pc);
        if (!ctx || !ctx->active.load(std::memory_order_acquire)) {
            rtcDeleteDataChannel(dc);
            return;
        }
        if (installChannelCallbacks(ctx, dc) != 0) {
            reportError(ctx, "Unable to install DataChannel callbacks");
        }
    } catch (...) {}
}

void retirePeer(const std::shared_ptr<PeerContext>& ctx) {
    if (!ctx) return;

    const std::string key = peerKey(ctx->peer_id.data());

    bool expected = true;
    if (!ctx->active.compare_exchange_strong(
            expected, false,
            std::memory_order_acq_rel,
            std::memory_order_acquire)) {
        return;
    }

    int dc = -1;
    int pc = -1;
    {
        std::lock_guard<std::mutex> handles_lock(ctx->handles_mutex);

        ctx->data_channel_open.store(false, std::memory_order_release);
        dc = ctx->dc;
        pc = ctx->pc;
        ctx->dc = -1;
        ctx->pc = -1;

        {
            std::lock_guard<std::mutex> lock(g_mutex);
            g_peers.erase(key);
            if (pc >= 0) g_pc_contexts.erase(pc);
            if (dc >= 0) g_dc_contexts.erase(dc);
        }
    }

    // Aucun verrou Heaven n'est détenu pendant close/delete.
    if (dc >= 0) {
        rtcClose(dc);
        rtcDeleteDataChannel(dc);
    }
    if (pc >= 0) {
        rtcDeletePeerConnection(pc);
    }
}

} // namespace

extern "C" {

int rtc_init(RTCMessageCallback on_message) {
    try {
        std::lock_guard<std::mutex> lock(g_mutex);
        g_legacy_callback = on_message;
        return 0;
    } catch (...) {
        return -1;
    }
}

int rtc_send(const char *, const char *, size_t) { return -1; }
void rtc_poll(void) {}
const char *rtc_get_local_sdp(void) { return ""; }
void rtc_set_remote_sdp(const char *) {}

int heaven_rtc_init(
    HeavenRtcDescriptionCallback on_description,
    HeavenRtcCandidateCallback on_candidate,
    HeavenRtcStateCallback on_state,
    HeavenRtcMessageCallback on_message,
    HeavenRtcErrorCallback on_error) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        std::lock_guard<std::mutex> lock(g_mutex);
        if (g_initialized) return -1;
        g_callbacks = {on_description, on_candidate, on_state,
                       on_message, on_error};
        g_initialized = true;
        return 0;
    } catch (...) {
        return -1;
    }
}

int heaven_rtc_peer_create(const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
                           int role) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        if (!peer_id) return -1;
        if (role != HEAVEN_RTC_ROLE_INITIATOR &&
            role != HEAVEN_RTC_ROLE_RECEIVER) return -1;

        const std::string key = peerKey(peer_id);
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            if (!g_initialized || g_peers.find(key) != g_peers.end()) return -1;
        }

        auto ctx = std::make_shared<PeerContext>();
        std::memcpy(ctx->peer_id.data(), peer_id, HEAVEN_RTC_PEER_ID_SIZE);

        rtcConfiguration config{};
        const int pc = rtcCreatePeerConnection(&config);
        if (pc < 0) return -1;
        ctx->pc = pc;

        bool duplicate = false;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            duplicate = !g_initialized || g_peers.find(key) != g_peers.end();
            if (!duplicate) {
                g_peers.emplace(key, ctx);
                g_pc_contexts[pc] = ctx;
            }
        }
        if (duplicate) {
            rtcDeletePeerConnection(pc);
            return -1;
        }

        rtcSetUserPointer(pc, &g_user_pointer_sentinel);

        if (rtcSetLocalDescriptionCallback(pc, onLocalDescription) != RTC_ERR_SUCCESS ||
            rtcSetLocalCandidateCallback(pc, onLocalCandidate) != RTC_ERR_SUCCESS ||
            rtcSetStateChangeCallback(pc, onPeerState) != RTC_ERR_SUCCESS ||
            rtcSetDataChannelCallback(pc, onIncomingDataChannel) != RTC_ERR_SUCCESS) {
            retirePeer(ctx);
            return -1;
        }

        // L'initiateur crée le canal ; libdatachannel déclenche
        // automatiquement la négociation et l'offre locale.
        if (role == HEAVEN_RTC_ROLE_INITIATOR) {
            int channel_result = -1;
            {
                std::lock_guard<std::mutex> handles_lock(ctx->handles_mutex);
                if (ctx->active.load(std::memory_order_acquire) && ctx->pc >= 0) {
                    const int dc = rtcCreateDataChannel(ctx->pc, "heaven");
                    if (dc >= 0)
                        channel_result = installChannelCallbacksLocked(ctx, dc);
                }
            }
            if (channel_result != 0) {
                retirePeer(ctx);
                return -1;
            }
        }
        return 0;
    } catch (...) {
        return -1;
    }
}

int heaven_rtc_set_remote_description(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t *sdp, size_t sdp_len,
    const uint8_t *type, size_t type_len) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        if (!peer_id) return -1;
        std::string sdp_string, type_string;
        if (!makeCString(sdp, sdp_len, sdp_string) ||
            !makeCString(type, type_len, type_string)) return -1;
        if (type_string != "offer" && type_string != "answer") return -1;

        std::shared_ptr<PeerContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto it = g_peers.find(peerKey(peer_id));
            if (it == g_peers.end()) return -1;
            ctx = it->second;
        }
        std::lock_guard<std::mutex> handles_lock(ctx->handles_mutex);
        if (!ctx->active.load(std::memory_order_acquire) || ctx->pc < 0)
            return -1;
        return rtcSetRemoteDescription(ctx->pc, sdp_string.c_str(),
                                       type_string.c_str()) == RTC_ERR_SUCCESS
            ? 0 : -1;
    } catch (...) {
        return -1;
    }
}

int heaven_rtc_add_remote_candidate(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t *candidate, size_t candidate_len,
    const uint8_t *mid, size_t mid_len) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        if (!peer_id) return -1;
        std::string candidate_string, mid_string;
        if (!makeCString(candidate, candidate_len, candidate_string) ||
            !makeCString(mid, mid_len, mid_string, true)) return -1;

        std::shared_ptr<PeerContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto it = g_peers.find(peerKey(peer_id));
            if (it == g_peers.end()) return -1;
            ctx = it->second;
        }
        std::lock_guard<std::mutex> handles_lock(ctx->handles_mutex);
        if (!ctx->active.load(std::memory_order_acquire) || ctx->pc < 0)
            return -1;
        return rtcAddRemoteCandidate(ctx->pc, candidate_string.c_str(),
                                     mid_string.empty() ? nullptr : mid_string.c_str())
            == RTC_ERR_SUCCESS ? 0 : -1;
    } catch (...) {
        return -1;
    }
}

int heaven_rtc_send(const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
                    const uint8_t *data, size_t len) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        if (!peer_id || !validBytes(data, len) || len > INT_MAX) return -1;

        std::shared_ptr<PeerContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto it = g_peers.find(peerKey(peer_id));
            if (it == g_peers.end()) return -1;
            ctx = it->second;
        }
        std::lock_guard<std::mutex> handles_lock(ctx->handles_mutex);
        if (!ctx->active.load(std::memory_order_acquire) || ctx->dc < 0 ||
            !ctx->data_channel_open.load(std::memory_order_acquire))
            return -1;

        // Le C API libdatachannel accepte nullptr si size == 0, mais un
        // pointeur stable non nul évite toute arithmétique sur nullptr.
        static const char empty = 0;
        const char *bytes = len
            ? reinterpret_cast<const char *>(data) : &empty;
        return rtcSendMessage(ctx->dc, bytes, static_cast<int>(len))
            == RTC_ERR_SUCCESS ? 0 : -1;
    } catch (...) {
        return -1;
    }
}

int heaven_rtc_peer_close(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE]) {
    try {
        OperationGuard operation;
        if (!operation) return -1;
        if (!peer_id) return -1;
        std::shared_ptr<PeerContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            auto it = g_peers.find(peerKey(peer_id));
            if (it == g_peers.end()) return -1;
            ctx = it->second;
        }
        retirePeer(ctx);
        return 0;
    } catch (...) {
        return -1;
    }
}

void heaven_rtc_deinit(void) {
    {
        std::unique_lock<std::mutex> lock(g_lifecycle_mutex);
        if (g_shutting_down) return;
        g_shutting_down = true;
        g_lifecycle_cv.wait(lock, [] {
            return g_active_operations == 0;
        });
    }

    try {
        bool was_initialized = false;
        {
            std::lock_guard<std::mutex> lock(g_mutex);
            was_initialized = g_initialized;
        }

        if (was_initialized) {
            // Retire chaque pair sans conserver g_mutex pendant sa destruction.
            for (;;) {
                std::shared_ptr<PeerContext> ctx;
                {
                    std::lock_guard<std::mutex> lock(g_mutex);
                    if (g_peers.empty()) break;
                    ctx = g_peers.begin()->second;
                }
                retirePeer(ctx);
            }

            // Tous les appels publics sont maintenant quiescents.
            rtcCleanup();

            std::lock_guard<std::mutex> lock(g_mutex);
            g_initialized = false;
            g_callbacks = {};
        }
    } catch (...) {
        // Aucune exception ne traverse l'ABI C.
    }

    {
        std::lock_guard<std::mutex> lock(g_lifecycle_mutex);
        g_shutting_down = false;
    }
    g_lifecycle_cv.notify_all();
}

} // extern "C"
