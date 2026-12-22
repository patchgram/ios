//! Wallet key-rotation preparation backed by fresh provider state.

use crate::domain::{ProtectedSecretRead, SecretAccessReason, bounded_diagnostic};
use crate::transport::build_toncenter_v2_request;
use crate::wallet::crypto::SensitiveMnemonic;
use crate::wallet::key_rotation::{KeyRotationError, prepare_key_rotation as prepare_rotation};
use crate::wallet::private_key::{WalletSecret, recover_anchor};
use crate::{
    AccountStatus, PrepareKeyRotationRequest, PreparedKeyRotation, RecoveryPhrase,
    WalletClientConfig, WalletClientError,
};

use super::WalletClient;
use super::provider::parse_account;
use super::send_http::{
    PublicKeyAnswer, build_public_key_request, build_seqno_request, parse_public_key, parse_seqno,
};
use super::state::{OperationFamily, ensure_running};

#[uniffi::export]
impl WalletClient {
    /// Generates a new signing half and a signed Wallet rev00 key-change message.
    ///
    /// The client first fetches fresh account state through its configured
    /// provider. Active wallets use the on-chain `seqno` getter, while an
    /// account without deployed contract code uses sequence number zero and
    /// attaches anchor-based `StateInit`; only the initial 12-word phrase can
    /// sign such a deploying request, so a post-rotation phrase then fails with
    /// `KeyRotationUnavailable`. The client then asks the host to unlock the
    /// protected phrase. It does not update protected storage and does not
    /// submit the returned BOC. Private-key wallets return their anchor key
    /// followed by twelve fresh signing words. Active private-key wallets must
    /// match the current on-chain key. For an already rotated private-key wallet,
    /// preparation also verifies the complete key-change history so its address
    /// and new words can recover the anchor.
    ///
    /// The request, signed with the current signing key, carries the new key's
    /// wallet-address proof signature and the current signing key encrypted
    /// with the new one as
    /// `sha256(new_private_key ‖ "keyChangeSaltV1") XOR old_private_key`.
    /// The contract revision with bytecode hash
    /// `e30911420bef1191c09dce58b9df2b4ca4c2d9c383cc3b6a91170349ffa70e2c`
    /// publishes that value in its key-changed log, which lets
    /// [`WalletClient::decrypt_comment`] recover the replaced key later.
    pub async fn prepare_key_rotation(
        &self,
        request: PrepareKeyRotationRequest,
    ) -> Result<PreparedKeyRotation, WalletClientError> {
        self.prepare_key_rotation_internal(request, true).await
    }

    /// Prepares a key change backed up by the complete replacement secret.
    ///
    /// Use this explicit alternative when previous rotation history cannot
    /// recover the anchor. Private-key wallets return the original anchor in
    /// canonical hexadecimal followed by twelve fresh signing words; mnemonic
    /// wallets retain their original anchor half followed by twelve fresh words.
    /// The host must preserve that entire replacement secret. An address and
    /// only the new words are not guaranteed to recover this wallet.
    ///
    /// Only the history-recoverability check is skipped. Fresh account state,
    /// sequence number, active private-key wallet signing key, wallet identity,
    /// and expiration range are still validated. The signed message still
    /// encrypts the current signing key with the new key and does not repair
    /// older history. This method neither submits the message nor changes
    /// protected storage; it does not bypass submission or balance checks.
    pub async fn prepare_key_rotation_with_full_backup(
        &self,
        request: PrepareKeyRotationRequest,
    ) -> Result<PreparedKeyRotation, WalletClientError> {
        self.prepare_key_rotation_internal(request, false).await
    }
}

impl WalletClient {
    async fn prepare_key_rotation_internal(
        &self,
        request: PrepareKeyRotationRequest,
        require_recoverable_history: bool,
    ) -> Result<PreparedKeyRotation, WalletClientError> {
        if u32::try_from(request.valid_until).is_err() {
            return Err(key_rotation_error(
                "the expiration timestamp exceeds uint32",
            ));
        }

        let (generation, config, account_request, seqno_request, secret_request) = {
            let mut state = self.lock()?;
            ensure_running(&state)?;
            let secret_ref = state
                .config
                .local_secret_ref
                .clone()
                .ok_or(WalletClientError::LocalSigningUnavailable)?;
            if state.active_send.is_some() || state.active_resolution.is_some() {
                return Err(WalletClientError::SendAlreadyInProgress);
            }

            state.resolution_generation = state
                .resolution_generation
                .checked_add(1)
                .ok_or(WalletClientError::IdentifierExhausted)?;
            let generation = state.resolution_generation;
            let config = state.config.clone();

            let account_request = build_toncenter_v2_request(
                &config,
                state.allocate_request_id()?,
                "getAddressInformation",
                &[("address", config.address.as_str())],
            )?;

            let seqno_request = build_seqno_request(&config, state.allocate_request_id()?)?;
            state.active_resolution = Some((generation, Vec::new()));
            (
                generation,
                config,
                account_request,
                seqno_request,
                ProtectedSecretRead {
                    secret_ref,
                    reason: SecretAccessReason::PrepareKeyRotation,
                    prompt: "Authenticate to create a new wallet signing key".to_owned(),
                },
            )
        };

        let account = match self
            .execute_tracked_standalone_resolution_request(generation, &account_request)
            .await
        {
            Ok(result) => result
                .and_then(|body| parse_account(&body))
                .map_err(|error| self.fail_key_rotation(generation, error.developer_message))?,
            Err(error) => {
                self.discard_key_rotation_operation(generation);
                return Err(error);
            }
        };

        let (seqno, needs_state_init) = match account.status {
            AccountStatus::Active => (
                match self
                    .execute_tracked_standalone_resolution_request(generation, &seqno_request)
                    .await
                {
                    Ok(result) => result
                        .and_then(|body| parse_seqno(&body))
                        .map_err(|error| {
                            self.fail_key_rotation(generation, error.developer_message)
                        })?,
                    Err(error) => {
                        self.discard_key_rotation_operation(generation);
                        return Err(error);
                    }
                },
                false,
            ),
            AccountStatus::Nonexistent | AccountStatus::Uninitialized => (0, true),
            status @ (AccountStatus::Frozen | AccountStatus::Unknown) => {
                return Err(self.fail_key_rotation(
                    generation,
                    format!("wallet account state {status:?} does not permit key rotation"),
                ));
            }
        };

        let bytes = self
            .platform_host
            .read_protected_secret(secret_request)
            .await
            .map_err(|error| self.fail_key_rotation(generation, error.to_string()))?;
        self.ensure_key_rotation_current(generation)?;
        let secret = SensitiveMnemonic::from_bytes(bytes).map_err(|_| {
            self.discard_key_rotation_operation(generation);
            WalletClientError::InvalidProtectedSecret
        })?;

        self.verify_private_key_recovery(
            generation,
            &config,
            &secret,
            needs_state_init,
            require_recoverable_history,
        )
        .await?;

        let prepared = prepare_rotation(
            &secret,
            config.network,
            &config.address,
            seqno,
            needs_state_init,
            request.valid_until,
            request.message_kind,
        )
        .map_err(|error| match error {
            KeyRotationError::InvalidMnemonic => {
                self.discard_key_rotation_operation(generation);
                WalletClientError::InvalidProtectedSecret
            }
            KeyRotationError::WalletIdentityMismatch => self.fail_key_rotation(
                generation,
                "the protected mnemonic does not belong to this wallet",
            ),
            KeyRotationError::ExpirationOutOfRange => {
                self.fail_key_rotation(generation, "the expiration timestamp exceeds uint32")
            }
            KeyRotationError::RotatedWalletRequiresActiveAccount => self.fail_key_rotation(
                generation,
                "a rotated recovery phrase requires an already deployed wallet",
            ),
            KeyRotationError::Preparation => self.fail_key_rotation(
                generation,
                "failed to generate, sign, or serialize key-rotation data",
            ),
        })?;
        let replacement_phrase = prepared
            .replacement_mnemonic
            .as_str()
            .map_err(|_| {
                self.fail_key_rotation(generation, "generated recovery phrase is invalid")
            })?
            .to_owned();

        self.complete_key_rotation_operation(generation)?;
        Ok(PreparedKeyRotation {
            replacement_recovery_phrase: RecoveryPhrase {
                phrase: replacement_phrase,
            },
            new_public_key: prepared.new_public_key.to_vec(),
            signed_boc: prepared.signed_boc,
            seqno,
            valid_until: request.valid_until,
            message_kind: request.message_kind,
        })
    }

    /// Verify the active private-key wallet's current key. Address-and-words
    /// backups also require every previous rotation ciphertext to be recoverable.
    async fn verify_private_key_recovery(
        &self,
        generation: u64,
        config: &WalletClientConfig,
        secret: &SensitiveMnemonic,
        needs_state_init: bool,
        require_recoverable_history: bool,
    ) -> Result<(), WalletClientError> {
        let parsed = secret
            .as_str()
            .ok()
            .and_then(|phrase| WalletSecret::parse(phrase).ok());
        let Some(parsed) = parsed else {
            self.discard_key_rotation_operation(generation);
            return Err(WalletClientError::InvalidProtectedSecret);
        };
        if !matches!(parsed, WalletSecret::PrivateKey(_)) {
            return Ok(());
        }
        let keys = parsed.keys();
        let current_public_key = keys.signing.verifying_key().to_bytes();
        let is_initial_key = current_public_key == keys.anchor.verifying_key().to_bytes();
        if needs_state_init {
            if is_initial_key {
                return Ok(());
            }
            return Err(self.fail_key_rotation(
                generation,
                "a rotated recovery phrase requires an already deployed wallet",
            ));
        }
        let request = (|| {
            let mut state = self.lock()?;
            if !state.is_current(OperationFamily::Resolution, generation) {
                return Err(WalletClientError::StateUnavailable);
            }
            build_public_key_request(config, state.allocate_request_id()?, &config.address)
        })()
        .inspect_err(|_| self.discard_key_rotation_operation(generation))?;
        let answer = self
            .execute_tracked_standalone_resolution_request(generation, &request)
            .await
            .inspect_err(|_| self.discard_key_rotation_operation(generation))?
            .and_then(|body| parse_public_key(&body))
            .map_err(|_| {
                self.fail_key_rotation(
                    generation,
                    "the current wallet signing key could not be verified",
                )
            })?;
        if answer != PublicKeyAnswer::Key(current_public_key) {
            return Err(self.fail_key_rotation(
                generation,
                "the protected signing key is not the wallet's current key",
            ));
        }
        if is_initial_key || !require_recoverable_history {
            return Ok(());
        }
        // A cache sufficient to decrypt an old comment may predate a later
        // rotation. Always refresh before replacing an address-and-words backup.
        let changes = self
            .key_change_history(generation, &current_public_key, true)
            .await
            .map_err(|error| {
                if error == WalletClientError::StateUnavailable {
                    error
                } else {
                    self.fail_key_rotation(
                        generation,
                        "the wallet's complete key-change history could not be verified",
                    )
                }
            })?;
        self.ensure_key_rotation_current(generation)?;
        let recovered = recover_anchor(
            &keys.signing,
            &changes,
            config.address.as_address(),
            config.network,
        )
        .map_err(|_| {
            self.fail_key_rotation(
                generation,
                "the wallet's key-change history cannot recover its anchor",
            )
        })?;
        if recovered.verifying_key() != keys.anchor.verifying_key() {
            return Err(self.fail_key_rotation(
                generation,
                "the recovered anchor does not match the protected wallet",
            ));
        }
        Ok(())
    }

    fn ensure_key_rotation_current(&self, generation: u64) -> Result<(), WalletClientError> {
        let state = self.lock()?;
        if state.is_current(OperationFamily::Resolution, generation) {
            Ok(())
        } else {
            Err(WalletClientError::StateUnavailable)
        }
    }

    fn complete_key_rotation_operation(&self, generation: u64) -> Result<(), WalletClientError> {
        let mut state = self.lock()?;
        if !state.is_current(OperationFamily::Resolution, generation) {
            return Err(WalletClientError::StateUnavailable);
        }
        state.active_resolution = None;
        Ok(())
    }

    fn discard_key_rotation_operation(&self, generation: u64) {
        if let Ok(mut state) = self.lock()
            && state.is_current(OperationFamily::Resolution, generation)
        {
            state.active_resolution = None;
        }
    }

    fn fail_key_rotation(&self, generation: u64, message: impl AsRef<str>) -> WalletClientError {
        self.discard_key_rotation_operation(generation);
        key_rotation_error(message)
    }
}

fn key_rotation_error(message: impl AsRef<str>) -> WalletClientError {
    WalletClientError::KeyRotationUnavailable {
        diagnostic: bounded_diagnostic(message),
    }
}
