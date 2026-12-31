/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.enums.EPublishedFileQueryType
import `in`.dragonbra.javasteam.protobufs.steamclient.SteammessagesPublishedfileSteamclient.CPublishedFile_QueryFiles_Request

internal fun workshopQuery(
    text: String, page: Int, sort: String, days: Int?, required: List<String>,
    excluded: List<String>, mobileOnly: Boolean, perPage: Int = 50,
): CPublishedFile_QueryFiles_Request {
    val order = when (sort) {
        "toprated" -> EPublishedFileQueryType.RankedByVote
        "trend" -> EPublishedFileQueryType.RankedByTrend
        "mostrecent" -> EPublishedFileQueryType.RankedByPublicationDate
        "mostupvotes" -> EPublishedFileQueryType.RankedByVotesUp
        "totaluniquesubscribers" -> EPublishedFileQueryType.RankedByTotalUniqueSubscriptions
        else -> throw UserFailure("不支持该工坊排序")
    }
    val request = CPublishedFile_QueryFiles_Request.newBuilder()
        .setAppid(APP_ID).setCreatorAppid(APP_ID).setQueryType(order.code()).setPage(page)
        .setNumperpage(perPage.coerceIn(1, 100))
        .setFiletype(0).setLanguage(6).setMatchAllTags(true).addAllRequiredtags(required)
        .addAllExcludedtags(excluded).setReturnDetails(true).setReturnTags(true)
        .setReturnShortDescription(true)
    if (text.isNotBlank()) request.searchText = text
    if (days != null) request.days = days
    if (mobileOnly) {
        // Desktop's mobile filter uses a workshop key/value condition, independent of resolution.
        request.addRequiredKvTagsBuilder().setKey("app_workshop_eula_version").setValue("3")
    }
    return request.build()
}
