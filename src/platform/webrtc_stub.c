// Stub RTC : API historique et API Heaven native.
// Le backend natif libdatachannel sera activé séparément.
#include "c_rtc.h"

int rtc_init(RTCMessageCallback on_message) {
    (void)on_message;
    return 0;
}

int rtc_send(const char* remote_peer_id, const char* data, size_t len) {
    (void)remote_peer_id;
    (void)data;
    (void)len;
    return -1;
}

void rtc_poll(void) {}
const char* rtc_get_local_sdp(void) { return ""; }
void rtc_set_remote_sdp(const char* sdp) { (void)sdp; }

int heaven_rtc_init(
    HeavenRtcDescriptionCallback on_description,
    HeavenRtcCandidateCallback on_candidate,
    HeavenRtcStateCallback on_state,
    HeavenRtcMessageCallback on_message,
    HeavenRtcErrorCallback on_error
) {
    (void)on_description;
    (void)on_candidate;
    (void)on_state;
    (void)on_message;
    (void)on_error;
    return -1;
}

int heaven_rtc_peer_create(const uint8_t peer_id[16], int role) {
    (void)peer_id;
    (void)role;
    return -1;
}

int heaven_rtc_set_remote_description(
    const uint8_t peer_id[16],
    const uint8_t* sdp, size_t sdp_len,
    const uint8_t* type, size_t type_len
) {
    (void)peer_id; (void)sdp; (void)sdp_len; (void)type; (void)type_len;
    return -1;
}

int heaven_rtc_add_remote_candidate(
    const uint8_t peer_id[16],
    const uint8_t* candidate, size_t candidate_len,
    const uint8_t* mid, size_t mid_len
) {
    (void)peer_id; (void)candidate; (void)candidate_len; (void)mid; (void)mid_len;
    return -1;
}

int heaven_rtc_send(const uint8_t peer_id[16], const uint8_t* data, size_t len) {
    (void)peer_id; (void)data; (void)len;
    return -1;
}

int heaven_rtc_peer_close(const uint8_t peer_id[16]) {
    (void)peer_id;
    return -1;
}

void heaven_rtc_deinit(void) {}
