/* accessvocaster.h: the C interface to accessvocaster-core.
 *
 * Hand written and checked against src/lib.rs by a test, so the two cannot
 * drift (cargo test -p accessvocaster-ffi).
 *
 * Rules:
 * - One serial queue owns a core. Call every function from that queue.
 * - Callbacks run on the calling queue, inside the function that caused
 *   them, after the core has finished its own work. A callback may call the
 *   core again.
 * - Strings passed to a callback are valid until the callback returns. Copy
 *   what you keep. No other memory crosses the boundary.
 * - A stale or null handle returns AV_ERR_NULL and does nothing.
 * - After an internal error every call returns AV_ERR_FAILED and the status
 *   kind is AV_STATUS_FAILED. Stop all sound and show the failed text.
 */
#ifndef ACCESSVOCASTER_H
#define ACCESSVOCASTER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AV_ABI_VERSION 1u

/* Return codes. Settings validation results are positive. */
#define AV_OK 0
#define AV_ERR_NULL (-1)
#define AV_ERR_FAILED (-2)
#define AV_ERR_UTF8 (-3)
#define AV_SETTINGS_SYNTAX 1
#define AV_SETTINGS_WRONG_TYPE 2
#define AV_SETTINGS_OUT_OF_RANGE 3
#define AV_SETTINGS_UNSUPPORTED_VERSION 4

/* av_status.kind */
#define AV_STATUS_NO_OUTPUT 0
#define AV_STATUS_OUTPUT_LOST 1
#define AV_STATUS_NOT_CONNECTED 2
#define AV_STATUS_RUNNING 3
#define AV_STATUS_PAUSED 4
#define AV_STATUS_BUSY 5
#define AV_STATUS_FAILED 6

/* av_status.mute values */
#define AV_MUTE_LIVE 0
#define AV_MUTE_MUTED 1
#define AV_MUTE_UNKNOWN 2

/* av_on_output_state_changed values */
#define AV_OUTPUT_AVAILABLE 0
#define AV_OUTPUT_LOST 1
#define AV_OUTPUT_NONE_CHOSEN 2
/* The user chose an output. Nothing is announced; use this, not AVAILABLE,
 * when an output is picked, so "Announcements resumed" is not spoken. */
#define AV_OUTPUT_CHOSEN 3

/* av_announcement.tone */
#define AV_TONE_NONE 0
#define AV_TONE_MUTED 1
#define AV_TONE_UNMUTED 2
#define AV_TONE_REMINDER 3
#define AV_TONE_GAIN_HOST 4
#define AV_TONE_GAIN_GUEST 5
#define AV_TONE_SELECTED_HOST 6
#define AV_TONE_SELECTED_GUEST 7
#define AV_TONE_ENHANCE_ON 8
#define AV_TONE_ENHANCE_OFF 9
#define AV_TONE_AUTO_GAIN_START 10
#define AV_TONE_AUTO_GAIN_RESULT 11
#define AV_TONE_CONNECTED 12
#define AV_TONE_DISCONNECTED 13
#define AV_TONE_OUTPUT_RESUMED 14

/* av_announcement.priority, higher is more important */
#define AV_PRIORITY_REMINDER 0
#define AV_PRIORITY_NORMAL 1
#define AV_PRIORITY_STATUS 2
#define AV_PRIORITY_MUTE 3

/* av_announcement.group_kind. group_mic is 0 Host, 1 Guest, -1 for none. */
#define AV_GROUP_MUTE 0
#define AV_GROUP_GAIN 1
#define AV_GROUP_ENHANCE 2
#define AV_GROUP_SELECTION 3
#define AV_GROUP_REMINDER 4
#define AV_GROUP_CONNECTION 5
#define AV_GROUP_NONE 6

typedef struct av_core av_core;

typedef struct av_status {
    int32_t kind;
    int32_t mute[2];       /* Host, Guest: AV_MUTE_* */
    int32_t gain_db[2];    /* Host, Guest: decibels, or -1 when unknown */
    int32_t selection;     /* 0 Host, 1 Guest, -1 unknown */
    char untested_firmware[33]; /* empty, or the untested firmware text */
} av_status;

typedef struct av_announcement {
    uint64_t id;           /* pass back to av_on_announcement_done */
    int32_t tone;
    const char *phrase_key; /* empty when there is no cached phrase */
    const char *text;       /* text to show, and to speak if no phrase */
    int32_t priority;
    int32_t group_kind;
    int32_t group_mic;
    int32_t untested_notice; /* 1 for the untested firmware notice */
} av_announcement;

typedef struct av_callbacks {
    void (*announcement)(void *user, const av_announcement *a);
    void (*status_changed)(void *user, const av_status *s);
    /* The settings text to store, after av_settings_set succeeded. */
    void (*settings_changed)(void *user, const char *json);
    /* The settings text to store, after an untested firmware notice was
     * spoken. */
    void (*notice_seen_persist)(void *user, const char *json);
} av_callbacks;

uint32_t av_abi_version(void);

/* A new core that starts the reader inside the app bundle. NULL on failure. */
av_core *av_new(void);
/* Stops and waits for the reader, then frees the core. */
int32_t av_free(av_core *core);

/* Copies the table. A NULL table clears the callbacks. */
int32_t av_set_callbacks(av_core *core, const av_callbacks *callbacks, void *user);

/* Call about every 50 ms with a monotonic clock in milliseconds. */
int32_t av_poll(av_core *core, uint64_t now_ms);
int32_t av_get_status(av_core *core, av_status *out);

int32_t av_on_sleep(av_core *core);
int32_t av_on_wake(av_core *core);
int32_t av_on_output_state_changed(av_core *core, int32_t state);
int32_t av_on_announcement_done(av_core *core, uint64_t id);

/* Copies the settings text into buf like snprintf: at most cap bytes with a
 * final zero, and returns the full length without the zero, or an error. */
int32_t av_settings_get(av_core *core, char *buf, size_t cap);
/* Validates and applies a settings text. Nothing changes on an error. */
int32_t av_settings_set(av_core *core, const char *json);

int32_t av_set_silenced(av_core *core, int32_t silenced);
int32_t av_request_status_speech(av_core *core);
int32_t av_request_test_announcement(av_core *core);

#ifdef __cplusplus
}
#endif

#endif
