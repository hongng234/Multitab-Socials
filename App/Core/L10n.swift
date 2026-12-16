import Foundation

/// Chuỗi tiếng Việt / tiếng Anh. Tham số dạng {n}, {name}... (giống renderer/i18n.js của bản Windows)
enum L10n {
    static var lang = "vi"

    static func t(_ key: String, _ args: [String: Any] = [:]) -> String {
        let table = lang == "en" ? en : vi
        var s = table[key] ?? vi[key] ?? key
        for (k, v) in args { s = s.replacingOccurrences(of: "{\(k)}", with: "\(v)") }
        return s
    }

    static let vi: [String: String] = [
        // Điều hướng
        "navTabs": "Tab", "navMedia": "Media", "navDownloads": "Tải xuống", "navSettings": "Cài đặt",
        // Chung
        "ok": "OK", "cancel": "Hủy", "close": "Đóng", "done": "Xong", "delete": "Xóa", "rename": "Đổi tên",
        "clear": "Xóa hết", "none": "Không", "open": "Mở", "share": "Chia sẻ", "copyLink": "Chép link", "copied": "Đã chép",
        "type_all": "Tất cả", "type_photo": "Ảnh", "type_video": "Video", "type_gif": "GIF", "type_story": "Story",
        "sortLabel": "Xếp", "sort_seen": "Mới thấy", "sort_posted": "Mới đăng", "sort_oldest": "Cũ nhất", "sort_largest": "Lớn nhất",
        "sort_videoFirst": "Video trước", "sort_notDownloaded": "Chưa tải trước", "sort_random": "Ngẫu nhiên",
        "groupLabel": "Nhóm theo", "group_none": "Không nhóm", "group_user": "User", "group_day": "Ngày", "group_post": "Bài",
        "groupSortLabel": "Xếp nhóm user", "gsort_recent": "Mới nhất", "gsort_az": "A → Z", "gsort_count": "Nhiều media",
        "collapseAll": "Thu gọn hết", "expandAll": "Mở hết", "moreFilters": "Lọc thêm",
        "sizeLabel": "Cỡ ảnh", "size_all": "Mọi cỡ", "size_1080": "≥ 1080 px", "size_2000": "≥ 2000 px", "size_hideSmall": "Ẩn ảnh < 600 px",
        "orientLabel": "Hướng", "orient_all": "Mọi hướng", "orient_landscape": "Ngang", "orient_portrait": "Dọc", "orient_square": "Vuông",
        "colorLabel": "Màu", "color_all": "Mọi màu", "color_red": "Đỏ", "color_orange": "Cam", "color_yellow": "Vàng", "color_green": "Xanh lá",
        "color_blue": "Xanh dương", "color_purple": "Tím", "color_pink": "Hồng", "color_white": "Trắng", "color_gray": "Xám", "color_black": "Đen",
        "colorNote": "Lọc màu chỉ tính ảnh đã từng hiện trong lưới", "badgeStory": "Story",
        "newItems": "⬆ Có {n} bài mới", "newSince": "{n} media mới từ lần trước", "newSinceTitle": "Từ lần trước", "view": "Xem", "chipAll": "Tất cả",
        "newCollection": "Bộ sưu tập mới", "collectionName": "Tên bộ sưu tập", "create": "Tạo",
        "renameCollection": "Đổi tên bộ sưu tập", "deleteCollection": "Xóa bộ sưu tập", "deleteCollectionAsk": "Xóa bộ sưu tập này? File đã tải không bị xóa.",
        "addToCollection": "Thêm vào bộ sưu tập", "removeFromCollection": "Bỏ khỏi bộ sưu tập", "addedToCollection": "Đã thêm {n} vào ★ {name}",
        "downloadGroup": "Tải hết nhóm này",
        "cache": "Bộ nhớ đệm", "cachePosts": "Bài đã lưu", "cacheImages": "Ảnh đã lưu", "cacheClear": "Xóa bộ nhớ đệm",
        "cacheClearAsk": "Xóa bài và ảnh đã lưu? Lưới Media sẽ trống cho tới khi các tab tải lại.",
        "cacheNote": "Bài đã bắt và ảnh đã xem được giữ lại khi tắt app, mở lại không phải tải lại. Ảnh tối đa 400 MB, đầy thì tự xóa ảnh lâu không xem.",
        "copy": "Sao chép", "errLog": "Nhật ký lỗi", "errLogClear": "Xóa nhật ký", "errLogClearAsk": "Xóa toàn bộ nhật ký lỗi?",
        "errLogEmpty": "Chưa có lỗi nào.",
        "loadMore": "Tải thêm", "loadingMore": "Đang tải thêm…", "noMore": "Không thấy bài mới.", "retry": "Thử lại",
        "moreAdded": "Thêm {n} media", "moreNone": "Không có media mới", "moreNoTabs": "Không có tab nào để tải thêm",
        "searchNoAuto": "Đang tìm: không tự tải thêm khi kéo tới cuối.",
        "account": "Tài khoản", "add": "Thêm",
        "feeds": "Nhóm Media", "feedsEmpty": "Chưa có nhóm nào. Bấm + để tạo nhóm Tumblr Following hoặc nhóm theo danh sách blog.",
        "feedNewDash": "Nhóm Tumblr Following", "feedNewUsers": "Nhóm theo danh sách blog",
        "feedDefaultDash": "Tumblr Following", "feedDefaultUsers": "Blog chọn lọc", "feedUnnamed": "(chưa đặt tên)",
        "feedKindDash": "Dashboard Following", "feedKindUsers": "{n} blog",
        "feedShow": "Xem trong Media", "feedGone": "Nhóm này đã bị xóa.", "feedName": "Tên nhóm",
        "feedDeleteAsk": "Xóa nhóm \"{name}\"? Danh sách blog của nhóm sẽ mất.",
        "feedDashFoot": "Hiện bài mới của những blog bạn follow, lấy từ trang Dashboard → Following chạy ngầm. Kéo tới cuối lưới để tải thêm.",
        "feedUsersFoot": "Chỉ hiện bài của những blog trong danh sách, lấy từ mọi tab và nhóm khác, cộng bài lấy qua Tumblr API nếu bật.",
        "feedOpenDash": "Mở trang Dashboard", "feedOpenDashFoot": "Lần đầu dùng: mở trang để đăng nhập Tumblr (bằng tài khoản đã chọn ở trên).",
        "feedUseApi": "Lấy bài qua Tumblr API", "feedUseApiFoot": "Lấy được cả bài cũ của từng blog. Dùng API key của bạn trong Cài đặt; mỗi lần tải thêm lấy khoảng 10 blog.",
        "feedAddPlaceholder": "Tên blog, vd. t:service4cops", "feedAddFoot": "Gõ được nhiều tên cách nhau bằng dấu phẩy. Nhận cả t:tên, t tên, @tên, link blog. Vuốt để xóa.",
        "feedUsersN": "Blog ({n})", "feedAdded": "Đã thêm {n} blog.", "feedAlready": "Blog đã có trong nhóm.",
        "feedBadName": "Không hiểu tên blog.",
        "feedImport": "Nhập từ trang Following", "feedScrollAll": "Cuộn để lấy hết", "feedScan": "Quét trang",
        "feedImportHint": "Đang mở trang Following của bạn. Nếu chưa đăng nhập thì đăng nhập ở khung trên. Bấm \"Cuộn để lấy hết\" để đọc toàn bộ danh sách. App chỉ đọc, không follow / unfollow ai.",
        "feedFound": "Tìm thấy {n} blog ({new} chưa có trong nhóm)", "feedAddN": "Thêm {n}",
        "tbNoKey": "Chưa có Tumblr API key: nhập trong Cài đặt để lấy bài qua API.",
        "tbBadKey": "Tumblr từ chối API key. Kiểm tra lại key trong Cài đặt.",
        "tbRateLimited": "Tumblr API đang giới hạn số lần gọi. Thử lại sau 15 phút.",
        "errLogFoot": "Lỗi khi tải, đọc trang, lưu ảnh được ghi ở đây. Gặp lỗi thì bấm Sao chép rồi gửi cho người sửa app. Không có mật khẩu hay cookie; khóa trong link đã được che.",
        "stop": "Dừng", "pause": "Tạm dừng", "resume": "Tiếp tục", "select": "Chọn", "selectAll": "Chọn hết",
        "download": "Tải", "preview": "Xem trước", "space": "Dấu cách",
        // Tab
        "quickPlaceholder": "x:user, ig:user, bsky:user, t nasa, link…",
        "quickInvalid": "Không hiểu. Ví dụ: x:user, ig:user, tumblr:#art, tg:kenh, hoặc dán link.",
        "emptyTabs": "Chưa có tab nào.\nGõ x:user, ig:user, bsky:user, threads:user, tumblr:user, tg:kenh, fb:trang hoặc dán link vào ô bên trên.",
        "accountLabel": "Tài khoản", "accDefault": "Mặc định",
        "newGroup": "Nhóm mới", "renameGroup": "Đổi tên nhóm", "deleteGroup": "Xóa nhóm", "groupEmoji": "Biểu tượng nhóm",
        "confirmDeleteGroup": "Xóa nhóm \"{name}\" và mọi tab trong đó?",
        "renameTab": "Đổi tên tab", "deleteTab": "Xóa tab", "confirmDeleteTab": "Xóa tab này?",
        "tabEmoji": "Biểu tượng", "pin": "Ghim lên đầu", "unpin": "Bỏ ghim",
        "keepAwake": "Luôn thức (không tự ngủ)", "allowSleep": "Cho phép ngủ", "sleepTab": "Cho tab ngủ",
        "moveToGroup": "Chuyển sang nhóm", "autoRefresh": "Tự tải lại", "refreshOff": "Tắt", "everyMin": "Mỗi {n} phút",
        "reorderTabs": "Sắp xếp tab", "tabColumns": "Số cột", "oneColumn": "1 cột", "twoColumns": "2 cột",
        "tabGone": "Tab này đã bị xóa.",
        "bkPaste": "Thêm nhiều user một lúc", "bkPasteGo": "Thêm", "bkPastePf": "Nền tảng cho \"@user\" / \"#tag\"",
        "bkPasteHint": "Mỗi dòng một user (hoặc cách nhau bằng dấu phẩy): t staff, x user, b handle, th user, i user, @user, x #tag hoặc link. Dòng không ghi nền tảng sẽ dùng nền tảng bên dưới.",
        "pasteResult": "Đã thêm {n} tab.", "pasteBad": "Không hiểu",
        // Trang web
        "address": "Địa chỉ", "setAsTabUrl": "Dùng trang này làm địa chỉ của tab", "zoom": "Thu phóng",
        "autoScrolling": "Đang tự cuộn… ({n})",
        "dlAllSeen": "Tải hết media đã thấy ({n})", "dlAllNoRepost": "Tải hết, bỏ bài repost",
        "scroll10": "Tự cuộn 10 lần", "scrollAll": "Tự cuộn đến hết",
        "bulkResult": "Đã thêm {n} file vào hàng tải, bỏ qua {s} file đã có.",
        "dlNotFound": "Không tìm thấy media của bài này.",
        "dlQueued": "Đã thêm {n} file vào hàng tải (bỏ qua {s} file đã có).",
        "dlAllSkipped": "Đã tải rồi ({n} file).", "dlInQueue": "Đã có trong hàng tải.",
        // Media
        "mediaEmpty": "Chưa có media.\nMở tab và cuộn trang: ảnh/video của các bài đã hiện sẽ được gom vào đây.",
        "mediaCount": "{n} media", "mediaSearch": "Tìm theo chữ trong bài hoặc tên user",
        "mediaSource": "Nguồn", "allTabs": "Tất cả tab", "mediaType": "Loại",
        "typeAll": "Tất cả", "typePhoto": "Ảnh", "typeVideo": "Video", "typeGif": "GIF",
        "hideReposts": "Ẩn bài repost", "hideDownloaded": "Ẩn media đã tải", "columns": "Số cột",
        "selectedN": "Đã chọn {n}", "downloadPost": "Tải cả bài ({n})", "onlyUser": "Chỉ xem @{user}",
        "openPostTab": "Mở bài trong tab mới", "openedInNewTab": "Đã mở trong tab mới (xem ở mục Tab).",
        "mediaOfPost": "{i}/{n} trong bài", "videoNoPreview": "Không xem trước được video này. Bấm tải để lưu bản gốc.",
        // Tải xuống
        "dlQueueTitle": "Đang tải", "dlStats": "Đang tải {a} · chờ {q} · xong {d}",
        "cancelQueue": "Bỏ {n} file đang chờ", "failedTitle": "Lỗi ({n})", "retryAll": "Thử lại tất cả",
        "historyTitle": "Lịch sử ({n})", "historySearch": "Tìm user, nền tảng, tên file…",
        "historyFoot": "File lưu trong app Tệp: Trên iPhone → Multitab.",
        "clearHistory": "Xóa lịch sử tải", "confirmClearHistory": "Xóa toàn bộ lịch sử tải? (File đã lưu vẫn còn.)",
        "openFiles": "Mở thư mục trong app Tệp", "inPhotos": "Trong Ảnh", "fromPC": "Từ bản PC",
        "openPostSafari": "Mở bài trong Safari",
        "errNeedTgTab": "Cần mở tab Telegram Web (cùng tài khoản) để tải file này.",
        "errPhotosDenied": "Chưa cho phép lưu vào Ảnh. Vào Cài đặt iPhone → Multitab → Ảnh.",
        // Cài đặt
        "setLook": "Giao diện", "setLang": "Ngôn ngữ", "setTheme": "Chủ đề",
        "themeSystem": "Theo máy", "themeDark": "Tối", "themeLight": "Sáng",
        "setDownload": "Tải xuống", "saveTo": "Lưu vào",
        "savePhotos": "Ảnh", "saveFiles": "Tệp (Files)", "saveBoth": "Cả hai",
        "albumPerUser": "Tạo album theo user trong Ảnh", "skipDownloaded": "Bỏ qua file đã tải",
        "saveFoot": "Ảnh: xem ngay trong app Ảnh. Tệp: giữ tên file và thư mục /{platform}/{user}/ như bản PC (Trên iPhone → Multitab). File Ảnh không nhận (webm…) luôn lưu vào Tệp.",
        "fileNaming": "Đặt tên file", "nameTokens": "Thứ tự các phần trong tên",
        "nameTokensFoot": "Kéo để đổi thứ tự, vuốt để bỏ. Tên file dùng khi lưu vào Tệp.",
        "addToken": "Thêm phần…", "nameOptions": "Tùy chọn", "separator": "Ký tự phân cách",
        "dateFormat": "Định dạng ngày", "folderTemplate": "Thư mục ({platform}/{user})",
        "setWeb": "Trang web", "hoverButton": "Hiện nút ⬇ trên ảnh/video trong trang",
        "autoReveal": "Tự bấm \"Xem\" nội dung nhạy cảm", "maxLive": "Số trang chạy cùng lúc: {n}",
        "maxLiveFoot": "Tab khác sẽ \"ngủ\" (giữ ảnh chụp) để đỡ tốn bộ nhớ. iPhone ít RAM nên để 2–3.",
        "accounts": "Tài khoản", "accountsFoot": "Mỗi tài khoản có cookie riêng: một mạng có thể đăng nhập nhiều tài khoản, mỗi tab chọn dùng tài khoản nào.",
        "accountsHelp": "Nhấn giữ để đổi tên, đăng xuất hoặc xóa. Bạn tự đăng nhập trong từng trang. Đăng nhập Google bị chặn trong app: hãy dùng tài khoản/mật khẩu của chính mạng đó.",
        "addAccount": "Thêm tài khoản", "tabsUsing": "{n} tab dùng",
        "logout": "Đăng xuất (xóa cookie)", "confirmLogout": "Xóa cookie và dữ liệu trang của tài khoản này? Bạn sẽ phải đăng nhập lại.",
        "confirmDeleteAccount": "Xóa tài khoản này? Tab đang dùng sẽ chuyển về tài khoản mặc định.",
        "tumblrKey": "Consumer key", "tumblrKeyFoot": "Không bắt buộc. Có key thì tải Tumblr qua API chính thức. Bạn tự đăng ký app trên Tumblr rồi dán key vào đây.",
        "backup": "Sao lưu", "bkExport": "Sao lưu / Xuất…", "bkImport": "Khôi phục / Nhập file…",
        "bkExportTitle": "Sao lưu / Xuất dữ liệu", "bkImportTitle": "Khôi phục / Nhập dữ liệu",
        "bkWhat": "Chọn phần muốn xuất:", "bkTabs": "Nhóm và tab ({g} nhóm, {n} tab) + tên tài khoản",
        "bkSettings": "Cài đặt (đặt tên file, giao diện…)", "bkKey": "Kèm Tumblr API key",
        "bkQuick": "Lịch sử ô thêm tab ({n} dòng)", "bkHistory": "Lịch sử tải ({n} file)",
        "bkNoLogin": "File sao lưu không chứa mật khẩu hay cookie: sang máy khác cần đăng nhập lại từng tài khoản. Dùng được qua lại với bản PC.",
        "bkSave": "Lưu file…", "bkSaved": "Đã lưu file sao lưu.", "bkFileHas": "File này có:",
        "bkGroupsMode": "Nhóm và tab", "bkAppend": "Thêm vào (giữ nhóm hiện tại)", "bkReplace": "Thay toàn bộ nhóm hiện tại",
        "bkDoImport": "Nhập", "bkConfirmReplace": "Thay toàn bộ {g} nhóm hiện tại bằng nhóm trong file?",
        "bkImported": "Đã nhập: {s}", "bkPartGroups": "{n} nhóm", "bkPartSettings": "cài đặt",
        "bkPartQuick": "{n} dòng lịch sử ô thêm tab", "bkPartHistory": "{n} dòng lịch sử tải",
        "bkNothing": "Không có gì để nhập.", "importInvalid": "File không đúng định dạng sao lưu Multitab.",
        "about": "Thông tin", "version": "Phiên bản", "build": "Số build", "buildDate": "Ngày build",
        "howTo": "Hướng dẫn nhanh",
        "howToText": """
        1. Thêm tab: ở mục Tab, gõ x:user, ig:user, bsky:user, threads:user, tumblr:user, tg:kenh, fb:trang hoặc dán link rồi bấm +.

        2. Đăng nhập: mở tab và tự đăng nhập trong trang như trên Safari. Muốn dùng nhiều tài khoản của cùng một mạng: Cài đặt → Tài khoản → thêm tài khoản, rồi nhấn giữ tab → Tài khoản.

        3. Gom media: cuộn trang trong tab, ảnh/video của các bài đã hiện sẽ được gom vào mục Media. Nút ▣ dưới trang mở media của riêng tab đó.

        4. Tải bản gốc:
        • bấm nút ⬇ nhỏ trên ảnh/video trong trang;
        • hoặc nút tải dưới trang: tải hết những gì đã thấy, có thể tự cuộn để tải thêm;
        • hoặc ở mục Media: bấm Chọn, chọn nhiều rồi bấm Tải.
        File lưu vào Ảnh và/hoặc app Tệp (Trên iPhone → Multitab), chọn trong Cài đặt.

        5. Telegram: kênh công khai mở bằng tg:kenh. Nhóm riêng tư: mở Telegram Web trong tab, đăng nhập, vào nhóm, media sẽ hiện ở mục Media. Chỉ giữ một tab Telegram Web chạy.

        6. Tab ngủ: iPhone ít bộ nhớ nên chỉ vài trang chạy cùng lúc, tab khác hiện ảnh chụp lần cuối và thức dậy khi mở.

        7. Sao lưu: Cài đặt → Sao lưu. File dùng được qua lại với bản PC.

        8. App cài bằng Apple ID miễn phí hết hạn sau 7 ngày: mở Sideloadly cài lại (dữ liệu vẫn giữ).
        """,
    ]

    static let en: [String: String] = [
        "navTabs": "Tabs", "navMedia": "Media", "navDownloads": "Downloads", "navSettings": "Settings",
        "ok": "OK", "cancel": "Cancel", "close": "Close", "done": "Done", "delete": "Delete", "rename": "Rename",
        "clear": "Clear", "none": "None", "open": "Open", "share": "Share", "copyLink": "Copy link", "copied": "Copied",
        "type_all": "All", "type_photo": "Photos", "type_video": "Videos", "type_gif": "GIFs", "type_story": "Stories",
        "sortLabel": "Sort", "sort_seen": "Newest seen", "sort_posted": "Newest posted", "sort_oldest": "Oldest", "sort_largest": "Largest",
        "sort_videoFirst": "Videos first", "sort_notDownloaded": "Not downloaded first", "sort_random": "Random",
        "groupLabel": "Group by", "group_none": "No grouping", "group_user": "User", "group_day": "Day", "group_post": "Post",
        "groupSortLabel": "Order users", "gsort_recent": "Most recent", "gsort_az": "A → Z", "gsort_count": "Most media",
        "collapseAll": "Collapse all", "expandAll": "Expand all", "moreFilters": "More filters",
        "sizeLabel": "Size", "size_all": "Any size", "size_1080": "≥ 1080 px", "size_2000": "≥ 2000 px", "size_hideSmall": "Hide < 600 px",
        "orientLabel": "Orientation", "orient_all": "Any", "orient_landscape": "Landscape", "orient_portrait": "Portrait", "orient_square": "Square",
        "colorLabel": "Color", "color_all": "Any color", "color_red": "Red", "color_orange": "Orange", "color_yellow": "Yellow", "color_green": "Green",
        "color_blue": "Blue", "color_purple": "Purple", "color_pink": "Pink", "color_white": "White", "color_gray": "Gray", "color_black": "Black",
        "colorNote": "Color filter only covers images already shown in the grid", "badgeStory": "Story",
        "newItems": "⬆ {n} new posts", "newSince": "{n} new media since last time", "newSinceTitle": "Since last time", "view": "View", "chipAll": "All",
        "newCollection": "New collection", "collectionName": "Collection name", "create": "Create",
        "renameCollection": "Rename collection", "deleteCollection": "Delete collection", "deleteCollectionAsk": "Delete this collection? Downloaded files are kept.",
        "addToCollection": "Add to collection", "removeFromCollection": "Remove from collection", "addedToCollection": "Added {n} to ★ {name}",
        "downloadGroup": "Download this group",
        "cache": "Cache", "cachePosts": "Saved posts", "cacheImages": "Saved images", "cacheClear": "Clear cache",
        "cacheClearAsk": "Clear saved posts and images? The Media grid stays empty until tabs load again.",
        "cacheNote": "Captured posts and viewed images are kept when you close the app, so they don't reload. Images use up to 400 MB; the oldest unused ones are removed when full.",
        "copy": "Copy", "errLog": "Error log", "errLogClear": "Clear log", "errLogClearAsk": "Clear the whole error log?",
        "errLogEmpty": "No errors yet.",
        "loadMore": "Load more", "loadingMore": "Loading more…", "noMore": "No new posts found.", "retry": "Retry",
        "moreAdded": "{n} new media", "moreNone": "No new media", "moreNoTabs": "No tabs to load more from",
        "searchNoAuto": "Searching: reaching the end does not load more.",
        "account": "Account", "add": "Add",
        "feeds": "Media groups", "feedsEmpty": "No groups yet. Tap + to create a Tumblr Following group or a group from a list of blogs.",
        "feedNewDash": "Tumblr Following group", "feedNewUsers": "Group from a list of blogs",
        "feedDefaultDash": "Tumblr Following", "feedDefaultUsers": "Picked blogs", "feedUnnamed": "(untitled)",
        "feedKindDash": "Dashboard Following", "feedKindUsers": "{n} blogs",
        "feedShow": "Show in Media", "feedGone": "This group was deleted.", "feedName": "Group name",
        "feedDeleteAsk": "Delete group \"{name}\"? Its list of blogs will be lost.",
        "feedDashFoot": "Shows new posts from the blogs you follow, from the Dashboard → Following page running in the background. Reach the end of the grid to load more.",
        "feedUsersFoot": "Shows only posts from the blogs in the list, from every tab and other group, plus posts fetched with the Tumblr API when on.",
        "feedOpenDash": "Open the Dashboard page", "feedOpenDashFoot": "First time: open the page to log in to Tumblr (with the account chosen above).",
        "feedUseApi": "Fetch posts with the Tumblr API", "feedUseApiFoot": "Gets older posts of each blog too. Uses your API key from Settings; each load more fetches about 10 blogs.",
        "feedAddPlaceholder": "Blog name, e.g. t:service4cops", "feedAddFoot": "Several names separated by commas work. Accepts t:name, t name, @name and blog links. Swipe to remove.",
        "feedUsersN": "Blogs ({n})", "feedAdded": "Added {n} blogs.", "feedAlready": "Already in the group.",
        "feedBadName": "Could not read a blog name.",
        "feedImport": "Import from Following", "feedScrollAll": "Scroll to load all", "feedScan": "Scan page",
        "feedImportHint": "Opening your Following page. Log in in the frame above if needed. Tap \"Scroll to load all\" to read the whole list. The app only reads it and never follows or unfollows anyone.",
        "feedFound": "Found {n} blogs ({new} not in the group)", "feedAddN": "Add {n}",
        "tbNoKey": "No Tumblr API key: enter it in Settings to fetch posts with the API.",
        "tbBadKey": "Tumblr rejected the API key. Check the key in Settings.",
        "tbRateLimited": "The Tumblr API is rate limiting. Try again in 15 minutes.",
        "errLogFoot": "Errors from downloading, reading pages and saving photos are recorded here. When something goes wrong, tap Copy and send it to whoever fixes the app. No passwords or cookies; keys in links are hidden.",
        "stop": "Stop", "pause": "Pause", "resume": "Resume", "select": "Select", "selectAll": "Select all",
        "download": "Download", "preview": "Preview", "space": "Space",
        "quickPlaceholder": "x:user, ig:user, bsky:user, t nasa, link…",
        "quickInvalid": "Not understood. Examples: x:user, ig:user, tumblr:#art, tg:channel, or paste a link.",
        "emptyTabs": "No tabs yet.\nType x:user, ig:user, bsky:user, threads:user, tumblr:user, tg:channel, fb:page or paste a link above.",
        "accountLabel": "Account", "accDefault": "Default",
        "newGroup": "New group", "renameGroup": "Rename group", "deleteGroup": "Delete group", "groupEmoji": "Group icon",
        "confirmDeleteGroup": "Delete group \"{name}\" and all its tabs?",
        "renameTab": "Rename tab", "deleteTab": "Delete tab", "confirmDeleteTab": "Delete this tab?",
        "tabEmoji": "Icon", "pin": "Pin to top", "unpin": "Unpin",
        "keepAwake": "Keep awake (never sleep)", "allowSleep": "Allow sleep", "sleepTab": "Put tab to sleep",
        "moveToGroup": "Move to group", "autoRefresh": "Auto refresh", "refreshOff": "Off", "everyMin": "Every {n} min",
        "reorderTabs": "Reorder tabs", "tabColumns": "Columns", "oneColumn": "1 column", "twoColumns": "2 columns",
        "tabGone": "This tab was deleted.",
        "bkPaste": "Add many users at once", "bkPasteGo": "Add", "bkPastePf": "Platform for \"@user\" / \"#tag\"",
        "bkPasteHint": "One user per line (or comma separated): t staff, x user, b handle, th user, i user, @user, x #tag or a link. Lines without a platform use the platform below.",
        "pasteResult": "Added {n} tabs.", "pasteBad": "Not understood",
        "address": "Address", "setAsTabUrl": "Use this page as the tab's address", "zoom": "Zoom",
        "autoScrolling": "Auto scrolling… ({n})",
        "dlAllSeen": "Download all media seen ({n})", "dlAllNoRepost": "Download all, skip reposts",
        "scroll10": "Auto scroll 10 times", "scrollAll": "Auto scroll to the end",
        "bulkResult": "Queued {n} files, skipped {s} already downloaded.",
        "dlNotFound": "No media found for this post.",
        "dlQueued": "Queued {n} files (skipped {s} already downloaded).",
        "dlAllSkipped": "Already downloaded ({n} files).", "dlInQueue": "Already in the queue.",
        "mediaEmpty": "No media yet.\nOpen a tab and scroll: photos/videos of the posts shown are collected here.",
        "mediaCount": "{n} media", "mediaSearch": "Search post text or user name",
        "mediaSource": "Source", "allTabs": "All tabs", "mediaType": "Type",
        "typeAll": "All", "typePhoto": "Photos", "typeVideo": "Videos", "typeGif": "GIFs",
        "hideReposts": "Hide reposts", "hideDownloaded": "Hide downloaded", "columns": "Columns",
        "selectedN": "{n} selected", "downloadPost": "Download whole post ({n})", "onlyUser": "Only @{user}",
        "openPostTab": "Open post in a new tab", "openedInNewTab": "Opened in a new tab (see Tabs).",
        "mediaOfPost": "{i}/{n} in post", "videoNoPreview": "This video can't be previewed. Download to save the original.",
        "dlQueueTitle": "Downloading", "dlStats": "Active {a} · queued {q} · done {d}",
        "cancelQueue": "Cancel {n} queued files", "failedTitle": "Failed ({n})", "retryAll": "Retry all",
        "historyTitle": "History ({n})", "historySearch": "Search user, platform, file…",
        "historyFoot": "Files are saved in the Files app: On My iPhone → Multitab.",
        "clearHistory": "Clear download history", "confirmClearHistory": "Clear the whole download history? (Saved files stay.)",
        "openFiles": "Open folder in Files", "inPhotos": "In Photos", "fromPC": "From PC version",
        "openPostSafari": "Open post in Safari",
        "errNeedTgTab": "Open a Telegram Web tab (same account) to download this file.",
        "errPhotosDenied": "Saving to Photos isn't allowed. Go to iPhone Settings → Multitab → Photos.",
        "setLook": "Appearance", "setLang": "Language", "setTheme": "Theme",
        "themeSystem": "System", "themeDark": "Dark", "themeLight": "Light",
        "setDownload": "Downloads", "saveTo": "Save to",
        "savePhotos": "Photos", "saveFiles": "Files", "saveBoth": "Both",
        "albumPerUser": "Album per user in Photos", "skipDownloaded": "Skip already downloaded files",
        "saveFoot": "Photos: see them right away in the Photos app. Files: keeps file names and /{platform}/{user}/ folders like the PC version (On My iPhone → Multitab). Files Photos can't take (webm…) always go to Files.",
        "fileNaming": "File naming", "nameTokens": "Name parts order",
        "nameTokensFoot": "Drag to reorder, swipe to remove. Used for file names in Files.",
        "addToken": "Add part…", "nameOptions": "Options", "separator": "Separator",
        "dateFormat": "Date format", "folderTemplate": "Folder ({platform}/{user})",
        "setWeb": "Web pages", "hoverButton": "Show ⬇ button on photos/videos in pages",
        "autoReveal": "Auto click \"View\" on sensitive content", "maxLive": "Pages running at once: {n}",
        "maxLiveFoot": "Other tabs \"sleep\" (keeping a snapshot) to save memory. Use 2–3 on iPhone.",
        "accounts": "Accounts", "accountsFoot": "Each account has its own cookies: log in to several accounts of one network, each tab picks an account.",
        "accountsHelp": "Long press to rename, log out or delete. You log in yourself in each page. Google sign-in is blocked in apps: use the network's own login.",
        "addAccount": "Add account", "tabsUsing": "{n} tabs",
        "logout": "Log out (clear cookies)", "confirmLogout": "Clear cookies and site data of this account? You'll need to log in again.",
        "confirmDeleteAccount": "Delete this account? Its tabs move to the default account.",
        "tumblrKey": "Consumer key", "tumblrKeyFoot": "Optional. With a key, Tumblr downloads use the official API. Register an app on Tumblr yourself and paste the key here.",
        "backup": "Backup", "bkExport": "Back up / Export…", "bkImport": "Restore / Import file…",
        "bkExportTitle": "Back up / Export", "bkImportTitle": "Restore / Import",
        "bkWhat": "Choose what to export:", "bkTabs": "Groups and tabs ({g} groups, {n} tabs) + account names",
        "bkSettings": "Settings (file naming, appearance…)", "bkKey": "Include Tumblr API key",
        "bkQuick": "Quick add history ({n} lines)", "bkHistory": "Download history ({n} files)",
        "bkNoLogin": "Backups contain no passwords or cookies: log in again on another device. Works with the PC version too.",
        "bkSave": "Save file…", "bkSaved": "Backup saved.", "bkFileHas": "This file has:",
        "bkGroupsMode": "Groups and tabs", "bkAppend": "Add (keep current groups)", "bkReplace": "Replace all current groups",
        "bkDoImport": "Import", "bkConfirmReplace": "Replace all {g} current groups with the groups in the file?",
        "bkImported": "Imported: {s}", "bkPartGroups": "{n} groups", "bkPartSettings": "settings",
        "bkPartQuick": "{n} quick add lines", "bkPartHistory": "{n} history lines",
        "bkNothing": "Nothing to import.", "importInvalid": "Not a Multitab backup file.",
        "about": "About", "version": "Version", "build": "Build", "buildDate": "Build date",
        "howTo": "Quick guide",
        "howToText": """
        1. Add tabs: in Tabs, type x:user, ig:user, bsky:user, threads:user, tumblr:user, tg:channel, fb:page or paste a link, then tap +.

        2. Log in: open the tab and log in inside the page like in Safari. For several accounts of one network: Settings → Accounts → add, then long press a tab → Account.

        3. Collect media: scroll in a tab; photos/videos of the posts shown are collected in Media. The ▣ button under a page shows that tab's media.

        4. Download originals:
        • tap the small ⬇ button on a photo/video in the page;
        • or the download button under the page: everything seen, with optional auto scroll;
        • or in Media: tap Select, pick items, tap Download.
        Files go to Photos and/or the Files app (On My iPhone → Multitab), set in Settings.

        5. Telegram: public channels open with tg:channel. Private groups: open Telegram Web in a tab, log in, open the group; its media shows in Media. Keep only one Telegram Web tab running.

        6. Sleeping tabs: iPhone has little memory, so only a few pages run at once; others show their last snapshot and wake up when opened.

        7. Backup: Settings → Backup. Works with the PC version.

        8. Apps installed with a free Apple ID expire after 7 days: reinstall with Sideloadly (your data stays).
        """,
    ]
}
