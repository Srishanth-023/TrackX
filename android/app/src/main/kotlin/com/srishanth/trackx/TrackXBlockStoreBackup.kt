package com.srishanth.trackx

import android.content.Context
import com.google.android.gms.auth.blockstore.Blockstore
import com.google.android.gms.auth.blockstore.BlockstoreClient
import com.google.android.gms.auth.blockstore.DeleteBytesRequest
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest
import com.google.android.gms.auth.blockstore.StoreBytesData
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import java.security.MessageDigest

/**
 * Native Google Play Services Block Store bridge for TrackX automatic E2EE
 * recovery backup and restore.
 *
 * Security invariants:
 * - Never calls [BlockstoreClient.storeBytes] unless
 *   [BlockstoreClient.isEndToEndEncryptionAvailable] explicitly returns `true`.
 * - Scopes every stored key strictly by `(scope, uid)` SHA-256 digest within
 *   the 64-byte Block Store key limit.
 * - Never claims off-device cloud sync completion because Block Store provides
 *   no API/callback verifying Google Backup upload completion.
 */
internal class TrackXBlockStoreBackup(private val context: Context) {
    private companion object {
        const val KEY_PREFIX = "tkx_e2ee_v1_"
        const val MAX_PAYLOAD_BYTES = 2048
        val SCOPE_REGEX = Regex("""[a-z][a-z0-9_-]{1,24}""")
    }

    private fun blockKey(scope: String, uid: String): String {
        require(SCOPE_REGEX.matches(scope)) { "Invalid environment scope." }
        require(uid.isNotEmpty() && uid.length <= 128) { "Invalid account ID." }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$scope:$uid".toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
            .take(32)
        return "$KEY_PREFIX$digest"
    }

    private fun isPlayServicesAvailable(): Boolean {
        val status = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
        return status == ConnectionResult.SUCCESS
    }

    fun checkAvailability(onComplete: (Map<String, Any?>) -> Unit) {
        if (!isPlayServicesAvailable()) {
            onComplete(
                mapOf(
                    "playServicesAvailable" to false,
                    "e2eeAvailable" to false,
                    "status" to "play_services_unavailable",
                ),
            )
            return
        }
        val client = Blockstore.getClient(context)
        client.isEndToEndEncryptionAvailable
            .addOnSuccessListener { e2ee ->
                onComplete(
                    mapOf(
                        "playServicesAvailable" to true,
                        "e2eeAvailable" to e2ee,
                        "status" to if (e2ee) "supported" else "e2ee_unavailable",
                    ),
                )
            }
            .addOnFailureListener {
                onComplete(
                    mapOf(
                        "playServicesAvailable" to false,
                        "e2eeAvailable" to false,
                        "status" to "unavailable",
                    ),
                )
            }
    }

    fun storeRecovery(
        scope: String,
        uid: String,
        payload: String,
        onComplete: (Map<String, Any?>) -> Unit,
        onError: (String, String) -> Unit,
    ) {
        val key = blockKey(scope, uid)
        val data = payload.toByteArray(Charsets.UTF_8)
        if (data.isEmpty() || data.size > MAX_PAYLOAD_BYTES) {
            data.fill(0)
            onError("blockstore-bounds", "Recovery backup payload exceeds allowed bounds.")
            return
        }
        if (!isPlayServicesAvailable()) {
            data.fill(0)
            onComplete(
                mapOf(
                    "saved" to false,
                    "playServicesAvailable" to false,
                    "e2eeAvailable" to false,
                    "cloudSyncVerified" to false,
                    "status" to "play_services_unavailable",
                ),
            )
            return
        }
        val client = Blockstore.getClient(context)
        client.isEndToEndEncryptionAvailable
            .addOnSuccessListener { e2ee ->
                if (!e2ee) {
                    data.fill(0)
                    onComplete(
                        mapOf(
                            "saved" to false,
                            "playServicesAvailable" to true,
                            "e2eeAvailable" to false,
                            "cloudSyncVerified" to false,
                            "status" to "e2ee_unavailable",
                        ),
                    )
                    return@addOnSuccessListener
                }
                val request = StoreBytesData.Builder()
                    .setKey(key)
                    .setBytes(data)
                    .setShouldBackupToCloud(true)
                    .build()
                client.storeBytes(request)
                    .addOnSuccessListener { bytesStored ->
                        data.fill(0)
                        onComplete(
                            mapOf(
                                "saved" to true,
                                "playServicesAvailable" to true,
                                "e2eeAvailable" to true,
                                "bytesStored" to bytesStored,
                                "cloudSyncVerified" to false,
                                "status" to "supported",
                            ),
                        )
                    }
                    .addOnFailureListener {
                        data.fill(0)
                        onComplete(
                            mapOf(
                                "saved" to false,
                                "playServicesAvailable" to true,
                                "e2eeAvailable" to true,
                                "cloudSyncVerified" to false,
                                "status" to "store_failed",
                            ),
                        )
                    }
            }
            .addOnFailureListener {
                data.fill(0)
                onComplete(
                    mapOf(
                        "saved" to false,
                        "playServicesAvailable" to false,
                        "e2eeAvailable" to false,
                        "cloudSyncVerified" to false,
                        "status" to "unavailable",
                    ),
                )
            }
    }

    fun retrieveRecovery(
        scope: String,
        uid: String,
        onComplete: (Map<String, Any?>) -> Unit,
    ) {
        val key = blockKey(scope, uid)
        if (!isPlayServicesAvailable()) {
            onComplete(
                mapOf(
                    "available" to false,
                    "status" to "play_services_unavailable",
                    "payload" to null,
                ),
            )
            return
        }
        val client = Blockstore.getClient(context)
        val request = RetrieveBytesRequest.Builder()
            .setKeys(listOf(key))
            .build()
        client.retrieveBytes(request)
            .addOnSuccessListener { response ->
                val data = response.blockstoreDataMap[key]?.bytes
                val decoded = if (data != null && data.size <= MAX_PAYLOAD_BYTES) {
                    try {
                        String(data, Charsets.UTF_8)
                    } finally {
                        data.fill(0)
                    }
                } else {
                    data?.fill(0)
                    null
                }
                onComplete(
                    mapOf(
                        "available" to true,
                        "status" to if (decoded != null) "found" else "empty",
                        "payload" to decoded,
                    ),
                )
            }
            .addOnFailureListener {
                onComplete(
                    mapOf(
                        "available" to false,
                        "status" to "retrieve_failed",
                        "payload" to null,
                    ),
                )
            }
    }

    fun deleteRecovery(
        scope: String,
        uid: String,
        onComplete: (Boolean) -> Unit,
    ) {
        val key = blockKey(scope, uid)
        if (!isPlayServicesAvailable()) {
            onComplete(false)
            return
        }
        val request = DeleteBytesRequest.Builder()
            .setKeys(listOf(key))
            .build()
        Blockstore.getClient(context).deleteBytes(request)
            .addOnSuccessListener { deleted -> onComplete(deleted) }
            .addOnFailureListener { onComplete(false) }
    }

    fun clearAllForTestingReset(onComplete: (Boolean) -> Unit) {
        if (context.packageName != "com.srishanth.trackx.testing" || !isPlayServicesAvailable()) {
            onComplete(false)
            return
        }
        val request = DeleteBytesRequest.Builder()
            .setDeleteAll(true)
            .build()
        Blockstore.getClient(context).deleteBytes(request)
            .addOnSuccessListener { deleted -> onComplete(deleted) }
            .addOnFailureListener { onComplete(false) }
    }
}
