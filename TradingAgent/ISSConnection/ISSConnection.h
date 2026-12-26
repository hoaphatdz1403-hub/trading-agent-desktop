#pragma once
#include <curl/curl.h>

// Swift cannot call curl_easy_setopt's variadic interface directly.
// Only the caller's validated HTTPS ISS URL is used, with no proxy, cookies,
// redirects or netrc. Resetting the handle preserves live TLS connections.
static inline CURLcode ISSRead(CURL *client, const char *url, const char *root,
                               const char *agent, long connectTime, long totalTime,
                               curl_write_callback writeData, void *buffer,
                               curl_xferinfo_callback progress, long *response) {
    curl_easy_reset(client);
    struct curl_slist *headers = curl_slist_append(NULL, "Accept: application/json");
    if (!headers) return CURLE_OUT_OF_MEMORY;
    CURLcode result;
    #define ISS_SET(opt, val) do { result = curl_easy_setopt(client, opt, val); if (result) goto done; } while (0)
    ISS_SET(CURLOPT_URL, url);
    ISS_SET(CURLOPT_HTTPGET, 1L);
    ISS_SET(CURLOPT_PROXY, "");
    ISS_SET(CURLOPT_FOLLOWLOCATION, 0L);
    ISS_SET(CURLOPT_NOSIGNAL, 1L);
    ISS_SET(CURLOPT_HTTPHEADER, headers);
    ISS_SET(CURLOPT_USERAGENT, agent);
    ISS_SET(CURLOPT_ACCEPT_ENCODING, "");
    ISS_SET(CURLOPT_CAINFO, root);
    ISS_SET(CURLOPT_SSL_VERIFYPEER, 1L);
    ISS_SET(CURLOPT_SSL_VERIFYHOST, 2L);
    ISS_SET(CURLOPT_SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2);
    ISS_SET(CURLOPT_CONNECTTIMEOUT, connectTime);
    ISS_SET(CURLOPT_TIMEOUT, totalTime);
    ISS_SET(CURLOPT_MAXFILESIZE_LARGE, (curl_off_t)8388608);
    ISS_SET(CURLOPT_WRITEFUNCTION, writeData);
    ISS_SET(CURLOPT_WRITEDATA, buffer);
    ISS_SET(CURLOPT_NOPROGRESS, 0L);
    ISS_SET(CURLOPT_XFERINFOFUNCTION, progress);
    ISS_SET(CURLOPT_XFERINFODATA, buffer);
    #undef ISS_SET
    result = curl_easy_perform(client);
    if (result == CURLE_OK) result = curl_easy_getinfo(client, CURLINFO_RESPONSE_CODE, response);
done:
    curl_easy_reset(client);
    curl_slist_free_all(headers);
    return result;
}
