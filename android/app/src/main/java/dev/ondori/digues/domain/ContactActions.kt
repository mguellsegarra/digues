package dev.ondori.digues.domain

import dev.ondori.digues.R
import dev.ondori.digues.UserError
import dev.ondori.digues.core.*

internal suspend fun CoreClient.deleteContact(key: ContactKey) {
    if (key.contactId <= 9) throw UserError(R.string.d_this_contact_can_t_be_deleted)
    val accepted = rpc<Boolean?>("delete_contact", key.accountId, key.contactId)
    if (accepted == false) throw UserError(R.string.d_the_contact_couldn_t_be_removed_try_again_later)
}

internal suspend fun CoreClient.deleteContacts(accountId: Long, keys: Set<ContactKey>): BatchFailure<ContactKey>? {
    require(keys.all { it.accountId == accountId })
    return runInOrder(keys, ::deleteContact)
}
