//! Calls the runtime has and the `worker` crate doesn't offer yet, or not in a way that fits.
use wasm_bindgen::prelude::*;
use web_sys::{ReadableStream, WritableStream};
use worker::Storage;

#[wasm_bindgen]
extern "C" {
    type RawStorage;
    #[wasm_bindgen(method, catch, js_name = transactionSync)]
    fn transaction_sync(
        this: &RawStorage,
        run: &mut dyn FnMut() -> Result<JsValue, JsValue>,
    ) -> Result<JsValue, JsValue>;
    #[wasm_bindgen(method, getter)]
    fn kv(this: &RawStorage) -> Kv;

    type Kv;
    #[wasm_bindgen(method, catch)]
    fn get(this: &Kv, key: &str) -> Result<JsValue, JsValue>;
    #[wasm_bindgen(method, catch)]
    fn put(this: &Kv, key: &str, value: &str) -> Result<(), JsValue>;

    /// The runtime has Node's module, but worker-build can't bundle an import of it.
    #[wasm_bindgen(js_namespace = process, js_name = getBuiltinModule)]
    fn builtin_module(name: &str) -> Crypto;
    #[derive(Clone)]
    type Crypto;
    #[wasm_bindgen(method, js_name = createHash)]
    fn create_hash(this: &Crypto, algorithm: &str) -> Hash;
    #[wasm_bindgen(method, js_name = randomBytes)]
    fn random_bytes(this: &Crypto, count: u32) -> js_sys::Uint8Array;
    #[wasm_bindgen(method, js_name = randomUUID)]
    fn random_uuid(this: &Crypto) -> String;
    #[wasm_bindgen(method, catch, js_name = timingSafeEqual)]
    fn timing_safe_equal(this: &Crypto, a: &[u8], b: &[u8]) -> Result<bool, JsValue>;

    #[wasm_bindgen(method, js_name = createHmac)]
    fn create_hmac(this: &Crypto, algorithm: &str, key: &[u8]) -> Hash;
    #[wasm_bindgen(method, js_name = hkdfSync)]
    fn hkdf_sync(
        this: &Crypto,
        algorithm: &str,
        key: &[u8],
        salt: &[u8],
        info: &[u8],
        length: u32,
    ) -> js_sys::ArrayBuffer;
    #[wasm_bindgen(method, js_name = createCipheriv)]
    fn create_cipher(this: &Crypto, algorithm: &str, key: &[u8], nonce: &[u8]) -> Cipher;
    #[wasm_bindgen(method, js_name = createDecipheriv)]
    fn create_decipher(this: &Crypto, algorithm: &str, key: &[u8], nonce: &[u8]) -> Cipher;

    type Hash;
    #[wasm_bindgen(method)]
    fn update(this: &Hash, bytes: &[u8]);
    #[wasm_bindgen(method)]
    fn digest(this: &Hash) -> js_sys::Uint8Array;

    type Cipher;
    #[wasm_bindgen(method, catch, js_name = setAAD)]
    fn set_context(this: &Cipher, context: &[u8]) -> Result<(), JsValue>;
    #[wasm_bindgen(method, catch, js_name = setAuthTag)]
    fn set_tag(this: &Cipher, tag: &[u8]) -> Result<(), JsValue>;
    #[wasm_bindgen(method, catch)]
    fn update(this: &Cipher, bytes: &[u8]) -> Result<js_sys::Uint8Array, JsValue>;
    #[wasm_bindgen(method, catch, js_name = final)]
    fn finish(this: &Cipher) -> Result<js_sys::Uint8Array, JsValue>;
    #[wasm_bindgen(method, catch, js_name = getAuthTag)]
    fn tag(this: &Cipher) -> Result<js_sys::Uint8Array, JsValue>;

    #[wasm_bindgen(js_namespace = Intl, js_name = DateTimeFormat)]
    type DateFormat;
    #[wasm_bindgen(constructor, catch, js_namespace = Intl, js_class = "DateTimeFormat")]
    fn new(locale: &str, options: &JsValue) -> Result<DateFormat, JsValue>;
    #[wasm_bindgen(method, catch)]
    fn format(this: &DateFormat, at: f64) -> Result<String, JsValue>;

    type FixedLengthStream;
    #[wasm_bindgen(constructor, catch)]
    fn new(length: f64) -> Result<FixedLengthStream, JsValue>;
    #[wasm_bindgen(method, getter)]
    fn readable(this: &FixedLengthStream) -> ReadableStream;
    #[wasm_bindgen(method, getter)]
    fn writable(this: &FixedLengthStream) -> WritableStream;
}

fn raw(storage: &Storage) -> &RawStorage {
    JsCast::unchecked_ref(AsRef::<JsValue>::as_ref(storage.as_raw()))
}

/// Runs `work` as one step: when it returns an error, everything it wrote is undone.
#[track_caller]
pub fn transaction<T, E: From<JsValue>>(
    storage: &Storage,
    work: impl FnOnce() -> Result<T, E>,
) -> Result<T, E> {
    let mut work = Some(work);
    let mut done = None;
    let ended = raw(storage).transaction_sync(&mut || {
        done = work.take().map(|work| work());
        match done {
            Some(Ok(_)) => Ok(JsValue::UNDEFINED),
            _ => Err(JsValue::NULL), // the runtime undoes it, and gives this back
        }
    });
    match (ended, done) {
        (Ok(_), Some(Ok(value))) => Ok(value),
        (_, Some(Err(error))) => Err(error),
        (ended, _) => Err(E::from(ended.err().unwrap_or_default())),
    }
}

/// A word that an object keeps beside its tables.
pub fn word(storage: &Storage, key: &str) -> Result<Option<String>, JsValue> {
    Ok(raw(storage).kv().get(key)?.as_string())
}

pub fn set_word(storage: &Storage, key: &str, value: &str) -> Result<(), JsValue> {
    raw(storage).kv().put(key, value)
}

/// A number from the settings. The crate only reads texts and objects.
pub fn number(env: &worker::Env, name: &str) -> Result<f64, JsValue> {
    let value = js_sys::Reflect::get(env, &name.into())?;
    value.as_f64().ok_or(JsValue::NULL)
}

/// The date at a time in a time zone, such as `2026-03-01`. `None` if the runtime doesn't know the zone.
pub fn day_in(zone: &str, at: i64) -> Option<String> {
    let options = js_sys::Object::new();
    let wanted = [
        ("timeZone", zone),
        ("year", "numeric"),
        ("month", "2-digit"),
        ("day", "2-digit"),
    ];
    for (name, value) in wanted {
        js_sys::Reflect::set(&options, &name.into(), &value.into()).ok()?;
    }
    // Sweden writes a date the way a record does.
    let format = DateFormat::new("sv-SE", &options).ok()?;
    format.format(at as f64).ok()
}

/// Both ends of a pipe that takes this many bytes, neither fewer nor more.
pub fn pipe(bytes: u64) -> Result<(ReadableStream, WritableStream), JsValue> {
    let stream = FixedLengthStream::new(bytes as f64)?;
    Ok((stream.readable(), stream.writable()))
}

// MARK: Cryptography
// The runtime's own is many times faster than the same thing in WebAssembly. Node's version hashes
// in one go. `crypto.subtle` would let other requests in between.

thread_local! {
    static CRYPTO: Crypto = builtin_module("node:crypto");
}

fn crypto() -> Crypto {
    CRYPTO.with(Clone::clone)
}

/// The hash of something that comes in pieces.
pub struct Running(Hash);

impl Running {
    pub fn sha256() -> Self {
        Self(crypto().create_hash("sha256"))
    }

    /// Only to see whether R2 has what was sent. It doesn't keep out anyone who means harm.
    pub fn md5() -> Self {
        Self(crypto().create_hash("md5"))
    }

    pub fn update(&self, bytes: &[u8]) {
        self.0.update(bytes);
    }

    pub fn finish(self) -> Vec<u8> {
        self.0.digest().to_vec()
    }
}

pub fn sha256(bytes: &[u8]) -> Vec<u8> {
    let hash = Running::sha256();
    hash.update(bytes);
    hash.finish()
}

/// HMAC-SHA256.
pub fn keyed_hash(key: &[u8], text: &str) -> Vec<u8> {
    let hash = crypto().create_hmac("sha256", key);
    hash.update(text.as_bytes());
    hash.digest().to_vec()
}

/// HKDF-SHA256: a key of 32 bytes for one purpose. It says nothing about the first key, or about a
/// key for any other purpose.
pub fn key_for(key: &[u8], purpose: &str) -> Vec<u8> {
    let bytes = crypto().hkdf_sync("sha256", key, &[], purpose.as_bytes(), 32);
    js_sys::Uint8Array::new(&bytes).to_vec()
}

const CIPHER: &str = "aes-256-gcm";

/// AES-256-GCM. The tag, 16 bytes, comes last.
pub fn encrypt(key: &[u8], nonce: &[u8], context: &str, text: &[u8]) -> Result<Vec<u8>, JsValue> {
    let cipher = crypto().create_cipher(CIPHER, key, nonce);
    cipher.set_context(context.as_bytes())?;
    let mut result = cipher.update(text)?.to_vec();
    result.extend(cipher.finish()?.to_vec());
    result.extend(cipher.tag()?.to_vec());
    Ok(result)
}

/// Fails unless key, nonce, context and every byte are the ones from `encrypt`.
pub fn decrypt(
    key: &[u8],
    nonce: &[u8],
    context: &str,
    text: &[u8],
    tag: &[u8],
) -> Result<Vec<u8>, JsValue> {
    let cipher = crypto().create_decipher(CIPHER, key, nonce);
    cipher.set_context(context.as_bytes())?;
    cipher.set_tag(tag)?;
    let mut result = cipher.update(text)?.to_vec();
    result.extend(cipher.finish()?.to_vec());
    Ok(result)
}

/// Takes as long for a value that is almost right as for any other.
pub fn is_same(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && crypto().timing_safe_equal(a, b) == Ok(true)
}

pub fn random(count: u32) -> Vec<u8> {
    crypto().random_bytes(count).to_vec()
}

pub fn new_id() -> String {
    crypto().random_uuid()
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Nothing if it isn't hex.
pub fn from_hex(text: &str) -> Vec<u8> {
    let digits: Option<Vec<_>> = text.chars().map(|digit| digit.to_digit(16)).collect();
    let digits = digits.unwrap_or_default();
    let bytes = digits.chunks(2).map(|pair| match pair {
        [high, low] => u8::try_from(high * 16 + low).ok(),
        _ => None,
    });
    bytes.collect::<Option<_>>().unwrap_or_default()
}
