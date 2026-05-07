//! Minimal FFI bindings for `c-toxcore` (qTox-uyumlu Tox protokol kütüphanesi).
//!
//! Bu modül `tox.h`'nin ihtiyaç duyduğumuz alt kümesini kapsar. Tam tox.h binding
//! yerine, BTOX'un kullandığı fonksiyonları manuel olarak deklare ediyoruz.
//!
//! Linkleme: `build.rs` `libtoxcore.a` + `libsodium.a` statik kütüphanelerini
//! `vendor/android/<abi>/lib/` altından bulur ve linker'a verir.

#![allow(non_camel_case_types, non_snake_case, dead_code)]

use std::os::raw::{c_char, c_int, c_void};

pub type Tox = c_void;
pub type ToxOptions = c_void;

pub const TOX_ADDRESS_SIZE: usize = 38; // 32 pubkey + 4 nospam + 2 checksum
pub const TOX_PUBLIC_KEY_SIZE: usize = 32;
pub const TOX_SECRET_KEY_SIZE: usize = 32;
pub const TOX_NOSPAM_SIZE: usize = 4;
pub const TOX_MAX_NAME_LENGTH: usize = 128;
pub const TOX_MAX_STATUS_MESSAGE_LENGTH: usize = 1007;
pub const TOX_MAX_FRIEND_REQUEST_LENGTH: usize = 1016;
pub const TOX_MAX_MESSAGE_LENGTH: usize = 1372;

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_SAVEDATA_TYPE {
    NONE = 0,
    TOX_SAVE = 1,
    SECRET_KEY = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_PROXY_TYPE {
    NONE = 0,
    HTTP = 1,
    SOCKS5 = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_LOG_LEVEL {
    TRACE = 0,
    DEBUG = 1,
    INFO = 2,
    WARNING = 3,
    ERROR = 4,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_CONNECTION {
    NONE = 0,
    TCP = 1,
    UDP = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_USER_STATUS {
    NONE = 0,
    AWAY = 1,
    BUSY = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_MESSAGE_TYPE {
    NORMAL = 0,
    ACTION = 1,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_OPTIONS_NEW { OK = 0, MALLOC = 1 }

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_NEW {
    OK = 0,
    NULL = 1,
    MALLOC = 2,
    PORT_ALLOC = 3,
    PROXY_BAD_TYPE = 4,
    PROXY_BAD_HOST = 5,
    PROXY_BAD_PORT = 6,
    PROXY_NOT_FOUND = 7,
    LOAD_ENCRYPTED = 8,
    LOAD_BAD_FORMAT = 9,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_BOOTSTRAP {
    OK = 0,
    NULL = 1,
    BAD_HOST = 2,
    BAD_PORT = 3,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_FRIEND_ADD {
    OK = 0,
    NULL = 1,
    TOO_LONG = 2,
    NO_MESSAGE = 3,
    OWN_KEY = 4,
    ALREADY_SENT = 5,
    BAD_CHECKSUM = 6,
    SET_NEW_NOSPAM = 7,
    MALLOC = 8,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_FRIEND_SEND_MESSAGE {
    OK = 0,
    NULL = 1,
    FRIEND_NOT_FOUND = 2,
    FRIEND_NOT_CONNECTED = 3,
    SENDQ = 4,
    TOO_LONG = 5,
    EMPTY = 6,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_SET_INFO {
    OK = 0,
    NULL = 1,
    TOO_LONG = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_FILE_SEND {
    OK = 0,
    NULL = 1,
    FRIEND_NOT_FOUND = 2,
    FRIEND_NOT_CONNECTED = 3,
    NAME_TOO_LONG = 4,
    TOO_MANY = 5,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_ERR_FILE_SEND_CHUNK {
    OK = 0,
    NULL = 1,
    FRIEND_NOT_FOUND = 2,
    FRIEND_NOT_CONNECTED = 3,
    NOT_FOUND = 4,
    NOT_TRANSFERRING = 5,
    INVALID_LENGTH = 6,
    SENDQ = 7,
    WRONG_POSITION = 8,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_FILE_KIND {
    DATA = 0,
    AVATAR = 1,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum TOX_FILE_CONTROL {
    RESUME = 0,
    PAUSE = 1,
    CANCEL = 2,
}

// Callback türleri
pub type tox_self_connection_status_cb = unsafe extern "C" fn(*mut Tox, c_int, *mut c_void);
pub type tox_friend_request_cb =
    unsafe extern "C" fn(*mut Tox, *const u8, *const u8, usize, *mut c_void);
pub type tox_friend_message_cb =
    unsafe extern "C" fn(*mut Tox, u32, c_int, *const u8, usize, *mut c_void);
pub type tox_friend_connection_status_cb =
    unsafe extern "C" fn(*mut Tox, u32, c_int, *mut c_void);
pub type tox_friend_name_cb =
    unsafe extern "C" fn(*mut Tox, u32, *const u8, usize, *mut c_void);
pub type tox_friend_status_cb =
    unsafe extern "C" fn(*mut Tox, u32, c_int, *mut c_void);
pub type tox_friend_status_message_cb =
    unsafe extern "C" fn(*mut Tox, u32, *const u8, usize, *mut c_void);
pub type tox_file_recv_cb = unsafe extern "C" fn(
    *mut Tox,
    u32,
    u32,
    u32,
    u64,
    *const u8,
    usize,
    *mut c_void,
);
pub type tox_file_recv_chunk_cb = unsafe extern "C" fn(
    *mut Tox,
    u32,
    u32,
    u64,
    *const u8,
    usize,
    *mut c_void,
);
pub type tox_file_chunk_request_cb = unsafe extern "C" fn(
    *mut Tox,
    u32,
    u32,
    u64,
    usize,
    *mut c_void,
);

extern "C" {
    pub fn tox_options_new(error: *mut TOX_ERR_OPTIONS_NEW) -> *mut ToxOptions;
    pub fn tox_options_free(options: *mut ToxOptions);
    pub fn tox_options_set_ipv6_enabled(options: *mut ToxOptions, ipv6_enabled: bool);
    pub fn tox_options_set_udp_enabled(options: *mut ToxOptions, udp_enabled: bool);
    pub fn tox_options_set_local_discovery_enabled(options: *mut ToxOptions, enabled: bool);
    pub fn tox_options_set_savedata_type(options: *mut ToxOptions, ty: TOX_SAVEDATA_TYPE);
    pub fn tox_options_set_savedata_data(
        options: *mut ToxOptions,
        data: *const u8,
        length: usize,
    );

    pub fn tox_new(options: *const ToxOptions, error: *mut TOX_ERR_NEW) -> *mut Tox;
    pub fn tox_kill(tox: *mut Tox);

    pub fn tox_get_savedata_size(tox: *const Tox) -> usize;
    pub fn tox_get_savedata(tox: *const Tox, savedata: *mut u8);

    pub fn tox_self_get_address(tox: *const Tox, address: *mut u8);
    pub fn tox_self_get_public_key(tox: *const Tox, public_key: *mut u8);
    pub fn tox_self_get_nospam(tox: *const Tox) -> u32;
    pub fn tox_self_set_nospam(tox: *mut Tox, nospam: u32);
    pub fn tox_self_set_name(
        tox: *mut Tox,
        name: *const u8,
        length: usize,
        error: *mut TOX_ERR_SET_INFO,
    ) -> bool;
    pub fn tox_self_get_name_size(tox: *const Tox) -> usize;
    pub fn tox_self_get_name(tox: *const Tox, name: *mut u8);
    pub fn tox_self_set_status_message(
        tox: *mut Tox,
        message: *const u8,
        length: usize,
        error: *mut TOX_ERR_SET_INFO,
    ) -> bool;
    pub fn tox_self_get_status_message_size(tox: *const Tox) -> usize;
    pub fn tox_self_get_status_message(tox: *const Tox, message: *mut u8);
    pub fn tox_self_set_status(tox: *mut Tox, status: TOX_USER_STATUS);
    pub fn tox_self_get_status(tox: *const Tox) -> c_int;

    pub fn tox_iterate(tox: *mut Tox, user_data: *mut c_void);
    pub fn tox_iteration_interval(tox: *const Tox) -> u32;

    pub fn tox_bootstrap(
        tox: *mut Tox,
        host: *const c_char,
        port: u16,
        public_key: *const u8,
        error: *mut TOX_ERR_BOOTSTRAP,
    ) -> bool;
    pub fn tox_add_tcp_relay(
        tox: *mut Tox,
        host: *const c_char,
        port: u16,
        public_key: *const u8,
        error: *mut TOX_ERR_BOOTSTRAP,
    ) -> bool;

    pub fn tox_self_get_connection_status(tox: *const Tox) -> c_int;

    pub fn tox_friend_add(
        tox: *mut Tox,
        address: *const u8,
        message: *const u8,
        length: usize,
        error: *mut TOX_ERR_FRIEND_ADD,
    ) -> u32;
    pub fn tox_friend_add_norequest(
        tox: *mut Tox,
        public_key: *const u8,
        error: *mut TOX_ERR_FRIEND_ADD,
    ) -> u32;
    pub fn tox_friend_send_message(
        tox: *mut Tox,
        friend_number: u32,
        ty: TOX_MESSAGE_TYPE,
        message: *const u8,
        length: usize,
        error: *mut TOX_ERR_FRIEND_SEND_MESSAGE,
    ) -> u32;
    pub fn tox_friend_get_public_key(
        tox: *const Tox,
        friend_number: u32,
        public_key: *mut u8,
        error: *mut c_int,
    ) -> bool;
    pub fn tox_friend_get_connection_status(
        tox: *const Tox,
        friend_number: u32,
        error: *mut c_int,
    ) -> c_int;
    pub fn tox_friend_get_name_size(
        tox: *const Tox,
        friend_number: u32,
        error: *mut c_int,
    ) -> usize;
    pub fn tox_friend_get_name(
        tox: *const Tox,
        friend_number: u32,
        name: *mut u8,
        error: *mut c_int,
    ) -> bool;
    pub fn tox_friend_get_status(
        tox: *const Tox,
        friend_number: u32,
        error: *mut c_int,
    ) -> c_int;
    pub fn tox_friend_get_status_message_size(
        tox: *const Tox,
        friend_number: u32,
        error: *mut c_int,
    ) -> usize;
    pub fn tox_friend_get_status_message(
        tox: *const Tox,
        friend_number: u32,
        message: *mut u8,
        error: *mut c_int,
    ) -> bool;
    pub fn tox_self_get_friend_list_size(tox: *const Tox) -> usize;
    pub fn tox_self_get_friend_list(tox: *const Tox, friend_list: *mut u32);

    pub fn tox_callback_self_connection_status(tox: *mut Tox, cb: Option<tox_self_connection_status_cb>);
    pub fn tox_callback_friend_request(tox: *mut Tox, cb: Option<tox_friend_request_cb>);
    pub fn tox_callback_friend_message(tox: *mut Tox, cb: Option<tox_friend_message_cb>);
    pub fn tox_callback_friend_connection_status(tox: *mut Tox, cb: Option<tox_friend_connection_status_cb>);
    pub fn tox_callback_friend_name(tox: *mut Tox, cb: Option<tox_friend_name_cb>);
    pub fn tox_callback_friend_status(tox: *mut Tox, cb: Option<tox_friend_status_cb>);
    pub fn tox_callback_friend_status_message(tox: *mut Tox, cb: Option<tox_friend_status_message_cb>);
    pub fn tox_callback_file_recv(tox: *mut Tox, cb: Option<tox_file_recv_cb>);
    pub fn tox_callback_file_recv_chunk(tox: *mut Tox, cb: Option<tox_file_recv_chunk_cb>);
    pub fn tox_callback_file_chunk_request(tox: *mut Tox, cb: Option<tox_file_chunk_request_cb>);

    pub fn tox_file_send(
        tox: *mut Tox,
        friend_number: u32,
        kind: u32,
        file_size: u64,
        file_id: *const u8,
        filename: *const u8,
        filename_length: usize,
        error: *mut TOX_ERR_FILE_SEND,
    ) -> u32;
    pub fn tox_file_send_chunk(
        tox: *mut Tox,
        friend_number: u32,
        file_number: u32,
        position: u64,
        data: *const u8,
        length: usize,
        error: *mut TOX_ERR_FILE_SEND_CHUNK,
    ) -> bool;
    pub fn tox_file_control(
        tox: *mut Tox,
        friend_number: u32,
        file_number: u32,
        control: TOX_FILE_CONTROL,
        error: *mut c_int,
    ) -> bool;
}
