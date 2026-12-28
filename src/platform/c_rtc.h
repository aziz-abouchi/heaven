// src/platform/c_rtc.h
#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// API historique — conservée pendant la migration.
// Legacy ABI: remote_peer_id is a NUL-terminated 32-character hex PeerId.
// The versioned HeavenRtcMessageCallback below uses 16 raw binary bytes.
typedef void (*RTCMessageCallback)(
    const char* remote_peer_id,
    const char* msg,
    size_t len
);

int rtc_init(RTCMessageCallback on_message);
int rtc_send(const char* remote_peer_id, const char* data, size_t len);
void rtc_poll(void);
const char* rtc_get_local_sdp(void);
void rtc_set_remote_sdp(const char* sdp);
void on_rtc_message(const char* remote_peer_id, const char* msg, size_t len);

// API Heaven native versionnée.
// PeerId est toujours un identifiant binaire de 16 octets.
#define HEAVEN_RTC_PEER_ID_SIZE 16

typedef enum HeavenRtcRole {
    HEAVEN_RTC_ROLE_INITIATOR = 1,
    HEAVEN_RTC_ROLE_RECEIVER = 2
} HeavenRtcRole;

typedef enum HeavenRtcState {
    HEAVEN_RTC_STATE_NEW = 0,
    HEAVEN_RTC_STATE_CONNECTING = 1,
    HEAVEN_RTC_STATE_CONNECTED = 2,
    HEAVEN_RTC_STATE_DISCONNECTED = 3,
    HEAVEN_RTC_STATE_FAILED = 4,
    HEAVEN_RTC_STATE_CLOSED = 5
} HeavenRtcState;

// Les pointeurs de données sont empruntés et valides uniquement
// pendant l'exécution du callback. Le consommateur doit les copier.
typedef void (*HeavenRtcDescriptionCallback)(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* sdp,
    size_t sdp_len,
    const uint8_t* type,
    size_t type_len
);

typedef void (*HeavenRtcCandidateCallback)(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* candidate,
    size_t candidate_len,
    const uint8_t* mid,
    size_t mid_len
);

typedef void (*HeavenRtcStateCallback)(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    int state
);

typedef void (*HeavenRtcMessageCallback)(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* data,
    size_t len
);

typedef void (*HeavenRtcErrorCallback)(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* message,
    size_t len
);

// Enregistre les cinq callbacks. Retourne 0 en cas de succès.
int heaven_rtc_init(
    HeavenRtcDescriptionCallback on_description,
    HeavenRtcCandidateCallback on_candidate,
    HeavenRtcStateCallback on_state,
    HeavenRtcMessageCallback on_message,
    HeavenRtcErrorCallback on_error
);

// Crée une connexion. L'initiateur crée le DataChannel.
// Le récepteur attend le DataChannel entrant.
int heaven_rtc_peer_create(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    int role
);

// Applique une description distante : type = "offer" ou "answer".
int heaven_rtc_set_remote_description(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* sdp,
    size_t sdp_len,
    const uint8_t* type,
    size_t type_len
);

// Ajoute un candidat ICE distant.
int heaven_rtc_add_remote_candidate(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* candidate,
    size_t candidate_len,
    const uint8_t* mid,
    size_t mid_len
);

// Envoie un message binaire.
int heaven_rtc_send(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE],
    const uint8_t* data,
    size_t len
);

// Ferme et détruit la connexion du pair.
int heaven_rtc_peer_close(
    const uint8_t peer_id[HEAVEN_RTC_PEER_ID_SIZE]
);

// Arrête le backend et libère ses ressources.
void heaven_rtc_deinit(void);

#ifdef __cplusplus
}
#endif
