;; title: pocket-raindrop-instapaper-trifecta
;; version: 1.0.0
;; summary: Manages bookmark synchronization across Pocket, Raindrop, and Instapaper
;; description: A smart contract for tracking and managing bookmarks across multiple
;;              read-later services with on-chain storage and statistics

;; traits
;;

;; token definitions
;;

;; constants
;;
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-platform (err u102))
(define-constant err-bookmark-exists (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-input (err u105))

;; Maximum length for strings
(define-constant max-title-length u500)
(define-constant max-url-length u1000)
(define-constant max-platform-length u50)
(define-constant max-tags-length u200)

;; Platform identifiers
(define-constant platform-pocket "pocket")
(define-constant platform-raindrop "raindrop")
(define-constant platform-instapaper "instapaper")
(define-constant platform-medium "medium")

;; data vars
;;
(define-data-var bookmark-id-nonce uint u0)
(define-data-var total-bookmarks uint u0)
(define-data-var total-read uint u0)
(define-data-var total-unread uint u0)

;; data maps
;;

;; Main bookmark storage
(define-map bookmarks
  { bookmark-id: uint }
  {
    owner: principal,
    title: (string-ascii 500),
    url: (string-ascii 1000),
    platform: (string-ascii 50),
    tags: (string-ascii 200),
    is-read: bool,
    created-at: uint,
    read-at: (optional uint),
    sync-count: uint
  }
)

;; User statistics per platform
(define-map user-platform-stats
  { user: principal, platform: (string-ascii 50) }
  {
    total-bookmarks: uint,
    read-bookmarks: uint,
    unread-bookmarks: uint,
    last-sync: uint
  }
)

;; User bookmarks index
(define-map user-bookmarks
  { user: principal, index: uint }
  { bookmark-id: uint }
)

(define-map user-bookmark-count
  { user: principal }
  { count: uint }
)

;; Bookmark URL index to prevent duplicates
(define-map bookmark-url-index
  { user: principal, url: (string-ascii 1000) }
  { bookmark-id: uint }
)

;; Platform validation map
(define-map valid-platforms
  { platform: (string-ascii 50) }
  { is-valid: bool }
)

;; private functions
;;

;; Initialize valid platforms
(map-set valid-platforms { platform: "pocket" } { is-valid: true })
(map-set valid-platforms { platform: "raindrop" } { is-valid: true })
(map-set valid-platforms { platform: "instapaper" } { is-valid: true })
(map-set valid-platforms { platform: "medium" } { is-valid: true })

(define-private (is-valid-platform (platform (string-ascii 50)))
  (default-to false
    (get is-valid
      (map-get? valid-platforms { platform: platform })))
)

(define-private (increment-nonce)
  (let ((current-nonce (var-get bookmark-id-nonce)))
    (var-set bookmark-id-nonce (+ current-nonce u1))
    current-nonce)
)

(define-private (get-user-bookmark-count-internal (user principal))
  (default-to u0
    (get count (map-get? user-bookmark-count { user: user })))
)

(define-private (increment-user-bookmark-count (user principal))
  (let ((current-count (get-user-bookmark-count-internal user)))
    (map-set user-bookmark-count
      { user: user }
      { count: (+ current-count u1) })
    (+ current-count u1))
)

(define-private (update-platform-stats
    (user principal)
    (platform (string-ascii 50))
    (is-read bool)
    (increment bool)
    (current-height uint))
  (let (
    (current-stats (default-to
      { total-bookmarks: u0, read-bookmarks: u0, unread-bookmarks: u0, last-sync: u0 }
      (map-get? user-platform-stats { user: user, platform: platform })))
    (total-delta (if increment u1 u0))
    (read-delta (if (and increment is-read) u1 (if (and (not increment) is-read) u0 u0)))
    (unread-delta (if (and increment (not is-read)) u1 (if (and (not increment) (not is-read)) u0 u0)))
  )
    (map-set user-platform-stats
      { user: user, platform: platform }
      {
        total-bookmarks: (+ (get total-bookmarks current-stats) total-delta),
        read-bookmarks: (+ (get read-bookmarks current-stats) read-delta),
        unread-bookmarks: (+ (get unread-bookmarks current-stats) unread-delta),
        last-sync: current-height
      })
    true)
)

;; public functions
;;

;; Add a new bookmark
(define-public (add-bookmark
    (title (string-ascii 500))
    (url (string-ascii 1000))
    (platform (string-ascii 50))
    (tags (string-ascii 200)))
  (let (
    (new-bookmark-id (increment-nonce))
    (sender tx-sender)
    (current-height u0)
  )
    ;; Validate platform
    (asserts! (is-valid-platform platform) err-invalid-platform)
    
    ;; Check for duplicate URL
    (asserts! (is-none (map-get? bookmark-url-index { user: sender, url: url }))
      err-bookmark-exists)
    
    ;; Create bookmark
    (map-set bookmarks
      { bookmark-id: new-bookmark-id }
      {
        owner: sender,
        title: title,
        url: url,
        platform: platform,
        tags: tags,
        is-read: false,
        created-at: current-height,
        read-at: none,
        sync-count: u1
      })
    
    ;; Index bookmark by URL
    (map-set bookmark-url-index
      { user: sender, url: url }
      { bookmark-id: new-bookmark-id })
    
    ;; Add to user's bookmark list
    (let ((user-index (increment-user-bookmark-count sender)))
      (map-set user-bookmarks
        { user: sender, index: (- user-index u1) }
        { bookmark-id: new-bookmark-id }))
    
    ;; Update statistics
    (var-set total-bookmarks (+ (var-get total-bookmarks) u1))
    (var-set total-unread (+ (var-get total-unread) u1))
    (update-platform-stats sender platform false true current-height)
    
    (ok new-bookmark-id))
)

;; Mark bookmark as read
(define-public (mark-as-read (bookmark-id uint))
  (let (
    (bookmark (unwrap! (map-get? bookmarks { bookmark-id: bookmark-id }) err-not-found))
    (sender tx-sender)
    (current-height u0)
  )
    ;; Verify ownership
    (asserts! (is-eq (get owner bookmark) sender) err-unauthorized)
    
    ;; Check if already read
    (asserts! (not (get is-read bookmark)) err-invalid-input)
    
    ;; Update bookmark
    (map-set bookmarks
      { bookmark-id: bookmark-id }
      (merge bookmark {
        is-read: true,
        read-at: (some current-height)
      }))
    
    ;; Update global statistics
    (var-set total-read (+ (var-get total-read) u1))
    (var-set total-unread (- (var-get total-unread) u1))
    
    (ok true))
)

;; Mark bookmark as unread
(define-public (mark-as-unread (bookmark-id uint))
  (let (
    (bookmark (unwrap! (map-get? bookmarks { bookmark-id: bookmark-id }) err-not-found))
    (sender tx-sender)
  )
    ;; Verify ownership
    (asserts! (is-eq (get owner bookmark) sender) err-unauthorized)
    
    ;; Check if already unread
    (asserts! (get is-read bookmark) err-invalid-input)
    
    ;; Update bookmark
    (map-set bookmarks
      { bookmark-id: bookmark-id }
      (merge bookmark {
        is-read: false,
        read-at: none
      }))
    
    ;; Update global statistics
    (var-set total-read (- (var-get total-read) u1))
    (var-set total-unread (+ (var-get total-unread) u1))
    
    (ok true))
)

;; Sync bookmark (increment sync count)
(define-public (sync-bookmark (bookmark-id uint))
  (let (
    (bookmark (unwrap! (map-get? bookmarks { bookmark-id: bookmark-id }) err-not-found))
    (sender tx-sender)
    (current-height u0)
  )
    ;; Verify ownership
    (asserts! (is-eq (get owner bookmark) sender) err-unauthorized)
    
    ;; Update bookmark sync count
    (map-set bookmarks
      { bookmark-id: bookmark-id }
      (merge bookmark {
        sync-count: (+ (get sync-count bookmark) u1)
      }))
    
    ;; Update platform stats
    (update-platform-stats sender (get platform bookmark) (get is-read bookmark) false current-height)
    
    (ok true))
)

;; read only functions
;;

;; Get bookmark details
(define-read-only (get-bookmark (bookmark-id uint))
  (map-get? bookmarks { bookmark-id: bookmark-id })
)

;; Get user's bookmark by index
(define-read-only (get-user-bookmark-at-index (user principal) (index uint))
  (match (map-get? user-bookmarks { user: user, index: index })
    entry (map-get? bookmarks { bookmark-id: (get bookmark-id entry) })
    none)
)

;; Get total number of user's bookmarks
(define-read-only (get-user-bookmark-count (user principal))
  (ok (get-user-bookmark-count-internal user))
)

;; Get platform statistics for user
(define-read-only (get-user-platform-stats (user principal) (platform (string-ascii 50)))
  (map-get? user-platform-stats { user: user, platform: platform })
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-bookmarks: (var-get total-bookmarks),
    total-read: (var-get total-read),
    total-unread: (var-get total-unread),
    read-percentage: (if (> (var-get total-bookmarks) u0)
      (/ (* (var-get total-read) u100) (var-get total-bookmarks))
      u0)
  })
)

;; Check if bookmark exists for URL
(define-read-only (bookmark-exists-for-url (user principal) (url (string-ascii 1000)))
  (is-some (map-get? bookmark-url-index { user: user, url: url }))
)

;; Get bookmark ID by URL
(define-read-only (get-bookmark-id-by-url (user principal) (url (string-ascii 1000)))
  (map-get? bookmark-url-index { user: user, url: url })
)

