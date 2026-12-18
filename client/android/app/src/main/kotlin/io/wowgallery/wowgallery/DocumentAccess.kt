package io.wowgallery.wowgallery

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract

internal object DocumentAccess {
    fun documentId(root: Uri, target: Uri): String =
        if (root == target) DocumentsContract.getTreeDocumentId(root) else DocumentsContract.getDocumentId(target)

    fun check(context: Context, root: Uri, target: Uri) {
        if (root.scheme != "content" || target.scheme != "content" || root.authority != target.authority) throw SecurityException()
        val resolver = context.contentResolver
        if (!resolver.persistedUriPermissions.any { it.uri == root && it.isReadPermission }) throw SecurityException()
        val rootId = DocumentsContract.getTreeDocumentId(root)
        val targetId = documentId(root, target)
        if (targetId == rootId) return
        val rootDocument = DocumentsContract.buildDocumentUriUsingTree(root, rootId)
        val childDocument = DocumentsContract.buildDocumentUriUsingTree(root, targetId)
        if (!DocumentsContract.isChildDocument(resolver, rootDocument, childDocument)) throw SecurityException()
    }
}
