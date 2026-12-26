//! Group chats: vodozemac's Megolm. Each member has one outbound session per group; the other members get its key through their Olm sessions.
//! An inbound session reads from its first index on and nothing before it, so a member who joins later is handed the key at the index they may read from.
use flutter_rust_bridge::frb;

use vodozemac::megolm::{
    ExportedSessionKey, GroupSession, GroupSessionPickle, InboundGroupSession,
    InboundGroupSessionPickle, MegolmMessage, SessionConfig,
};

fn pickle_key(mut key: Vec<u8>) -> Result<[u8; 32], String> {
    let k = <[u8; 32]>::try_from(key.as_slice()).map_err(|_| "invalid key length".to_string());
    crate::c_api::wipe(&mut key);
    k
}

/// The member's own sending session of one group.
pub struct GroupOutbound {
    inner: GroupSession,
}

/// What reads the messages of one sending session, from [first_index] on.
pub struct GroupInbound {
    inner: InboundGroupSession,
}

#[frb(non_opaque)]
pub struct GroupPlain {
    pub plaintext: Vec<u8>,
    pub index: u32,
}

impl GroupOutbound {
    #[frb(sync)]
    pub fn new() -> GroupOutbound {
        GroupOutbound { inner: GroupSession::new(SessionConfig::version_1()) }
    }

    /// Also the session's Ed25519 public key: a message only opens under the session that signed it.
    #[frb(sync)]
    pub fn session_id(&self) -> String {
        self.inner.session_id()
    }

    /// The index of the next message.
    #[frb(sync)]
    pub fn index(&self) -> u32 {
        self.inner.message_index()
    }

    #[frb(sync)]
    pub fn encrypt(&mut self, mut plaintext: Vec<u8>) -> Vec<u8> {
        let message = self.inner.encrypt(&plaintext).to_bytes();
        crate::c_api::wipe(&mut plaintext);
        message
    }

    /// Reads this session's messages from the next one on. Made before the first message, it reads them all; the sender keeps it to hand the key to members later.
    #[frb(sync)]
    pub fn inbound(&self) -> GroupInbound {
        GroupInbound {
            inner: InboundGroupSession::new(&self.inner.session_key(), SessionConfig::version_1()),
        }
    }

    #[frb(sync)]
    pub fn pickle(&self, key: Vec<u8>) -> Result<String, String> {
        let mut k = pickle_key(key)?;
        let out = self.inner.pickle().encrypt(&k);
        crate::c_api::wipe(&mut k);
        Ok(out)
    }

    #[frb(sync)]
    pub fn from_pickle(pickle: String, key: Vec<u8>) -> Result<GroupOutbound, String> {
        let mut k = pickle_key(key)?;
        let p = GroupSessionPickle::from_encrypted(&pickle, &k);
        crate::c_api::wipe(&mut k);
        Ok(GroupOutbound { inner: GroupSession::from_pickle(p.map_err(|_| "invalid pickle")?) })
    }
}

impl GroupInbound {
    /// From the key another member sent. It proves nothing about who made the session: the caller checks the maker's signature over [session_id] first.
    #[frb(sync)]
    pub fn import(exported: String) -> Result<GroupInbound, String> {
        let key = ExportedSessionKey::from_base64(&exported).map_err(|_| "invalid key")?;
        Ok(GroupInbound { inner: InboundGroupSession::import(&key, SessionConfig::version_1()) })
    }

    #[frb(sync)]
    pub fn session_id(&self) -> String {
        self.inner.session_id()
    }

    #[frb(sync)]
    pub fn first_index(&self) -> u32 {
        self.inner.first_known_index()
    }

    /// Opens one message as often as asked; its signature, MAC and index are checked by vodozemac.
    #[frb(sync)]
    pub fn decrypt(&mut self, message: Vec<u8>) -> Result<GroupPlain, String> {
        let message = MegolmMessage::from_bytes(&message).map_err(|_| "invalid message")?;
        let plain = self.inner.decrypt(&message).map_err(|e| e.to_string())?;
        Ok(GroupPlain { plaintext: plain.plaintext, index: plain.message_index })
    }

    /// The key that reads from [index] on and nothing before it; null when this one does not reach back that far.
    #[frb(sync)]
    pub fn export_at(&mut self, index: u32) -> Option<String> {
        self.inner.export_at(index).map(|k| k.to_base64())
    }

    /// The one of the two that reads further back; null when they are not the same session (nothing is changed then).
    #[frb(sync)]
    pub fn merged(&self, other: &GroupInbound) -> Option<GroupInbound> {
        let mut a = InboundGroupSession::from_pickle(self.inner.pickle());
        let mut b = InboundGroupSession::from_pickle(other.inner.pickle());
        a.merge(&mut b).map(|inner| GroupInbound { inner })
    }

    #[frb(sync)]
    pub fn pickle(&self, key: Vec<u8>) -> Result<String, String> {
        let mut k = pickle_key(key)?;
        let out = self.inner.pickle().encrypt(&k);
        crate::c_api::wipe(&mut k);
        Ok(out)
    }

    #[frb(sync)]
    pub fn from_pickle(pickle: String, key: Vec<u8>) -> Result<GroupInbound, String> {
        let mut k = pickle_key(key)?;
        let p = InboundGroupSessionPickle::from_encrypted(&pickle, &k);
        crate::c_api::wipe(&mut k);
        Ok(GroupInbound { inner: InboundGroupSession::from_pickle(p.map_err(|_| "invalid pickle")?) })
    }
}

/// The index a locked group message was sent at, without opening it. Err for bytes that are no Megolm message.
#[frb(sync)]
pub fn group_message_index(message: Vec<u8>) -> Result<u32, String> {
    MegolmMessage::from_bytes(&message).map(|m| m.message_index()).map_err(|_| "invalid message".to_string())
}
