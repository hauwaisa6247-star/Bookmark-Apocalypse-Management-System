;; title: medium-clap-without-reading-detector
;; version: 1.0.0
;; summary: Analyzes engagement patterns to detect bookmarks clapped without reading
;; description: A psychological analysis system that tracks reading behavior and identifies
;;              suspiciously quick engagement patterns, generating honesty scores

;; traits
;;

;; token definitions
;;

;; constants
;;
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-already-analyzed (err u204))

;; Thresholds for detection
(define-constant suspicious-clap-time u10) ;; blocks (~10 minutes)
(define-constant min-read-time u30) ;; blocks (~30 minutes for average article)
(define-constant honesty-threshold u70) ;; 70% honesty score is "acceptable"

;; Score weights (out of 100)
(define-constant weight-read-status u40)
(define-constant weight-time-spent u30)
(define-constant weight-clap-timing u30)

;; data vars
;;
(define-data-var total-engagements uint u0)
(define-data-var suspicious-engagements uint u0)
(define-data-var total-claps uint u0)
(define-data-var unread-claps uint u0)

;; data maps
;;

;; Engagement records
(define-map engagement-records
  { engagement-id: uint }
  {
    user: principal,
    bookmark-reference: uint,
    clapped: bool,
    actually-read: bool,
    time-spent: uint,
    clap-time: uint,
    bookmark-time: uint,
    suspicious: bool,
    honesty-score: uint,
    created-at: uint
  }
)

;; User engagement statistics
(define-map user-engagement-stats
  { user: principal }
  {
    total-engagements: uint,
    total-claps: uint,
    unread-claps: uint,
    suspicious-count: uint,
    average-honesty-score: uint,
    last-engagement: uint
  }
)

;; Bookmark engagement tracking
(define-map bookmark-engagement
  { bookmark-reference: uint }
  { engagement-id: uint }
)

;; User engagement index
(define-map user-engagements
  { user: principal, index: uint }
  { engagement-id: uint }
)

(define-map user-engagement-count
  { user: principal }
  { count: uint }
)

;; Engagement ID tracker
(define-data-var engagement-id-nonce uint u0)

;; private functions
;;

(define-private (increment-engagement-nonce)
  (let ((current-nonce (var-get engagement-id-nonce)))
    (var-set engagement-id-nonce (+ current-nonce u1))
    current-nonce)
)

(define-private (get-user-engagement-count-internal (user principal))
  (default-to u0
    (get count (map-get? user-engagement-count { user: user })))
)

(define-private (increment-user-engagement-count (user principal))
  (let ((current-count (get-user-engagement-count-internal user)))
    (map-set user-engagement-count
      { user: user }
      { count: (+ current-count u1) })
    (+ current-count u1))
)

;; Calculate honesty score based on engagement metrics
(define-private (calculate-honesty-score
    (actually-read bool)
    (clapped bool)
    (time-spent uint)
    (clap-delay uint))
  (let (
    ;; Read status score (40 points max)
    (read-score (if actually-read weight-read-status u0))
    
    ;; Time spent score (30 points max)
    (time-score (if (>= time-spent min-read-time)
      weight-time-spent
      (/ (* time-spent weight-time-spent) min-read-time)))
    
    ;; Clap timing score (30 points max)
    ;; Suspicious if clapped quickly without reading
    (clap-score (if (not clapped)
      weight-clap-timing
      (if actually-read
        weight-clap-timing
        (if (< clap-delay suspicious-clap-time)
          u0
          (/ (* clap-delay weight-clap-timing) suspicious-clap-time)))))
  )
    (+ read-score (+ time-score clap-score)))
)

;; Determine if engagement is suspicious
(define-private (is-suspicious-engagement
    (clapped bool)
    (actually-read bool)
    (clap-delay uint))
  (and clapped
    (and (not actually-read)
      (< clap-delay suspicious-clap-time)))
)

;; Update user statistics
(define-private (update-user-stats
    (user principal)
    (clapped bool)
    (actually-read bool)
    (suspicious bool)
    (honesty-score uint)
    (current-height uint))
  (let (
    (current-stats (default-to
      {
        total-engagements: u0,
        total-claps: u0,
        unread-claps: u0,
        suspicious-count: u0,
        average-honesty-score: u0,
        last-engagement: u0
      }
      (map-get? user-engagement-stats { user: user })))
    (new-total (+ (get total-engagements current-stats) u1))
    (new-claps (if clapped (+ (get total-claps current-stats) u1) (get total-claps current-stats)))
    (new-unread-claps (if (and clapped (not actually-read))
      (+ (get unread-claps current-stats) u1)
      (get unread-claps current-stats)))
    (new-suspicious (if suspicious
      (+ (get suspicious-count current-stats) u1)
      (get suspicious-count current-stats)))
    (current-avg (get average-honesty-score current-stats))
    (new-avg (/ (+ (* current-avg (get total-engagements current-stats)) honesty-score) new-total))
  )
    (map-set user-engagement-stats
      { user: user }
      {
        total-engagements: new-total,
        total-claps: new-claps,
        unread-claps: new-unread-claps,
        suspicious-count: new-suspicious,
        average-honesty-score: new-avg,
        last-engagement: current-height
      })
    true)
)

;; public functions
;;

;; Analyze engagement and create record
(define-public (analyze-engagement
    (bookmark-reference uint)
    (clapped bool)
    (actually-read bool)
    (time-spent uint)
    (bookmark-time uint))
  (let (
    (sender tx-sender)
    (new-engagement-id (increment-engagement-nonce))
    (current-height u0)
    (clap-delay (if (> current-height bookmark-time)
      (- current-height bookmark-time)
      u0))
    (suspicious (is-suspicious-engagement clapped actually-read clap-delay))
    (honesty-score (calculate-honesty-score actually-read clapped time-spent clap-delay))
  )
    ;; Check if already analyzed
    (asserts! (is-none (map-get? bookmark-engagement { bookmark-reference: bookmark-reference }))
      err-already-analyzed)
    
    ;; Create engagement record
    (map-set engagement-records
      { engagement-id: new-engagement-id }
      {
        user: sender,
        bookmark-reference: bookmark-reference,
        clapped: clapped,
        actually-read: actually-read,
        time-spent: time-spent,
        clap-time: current-height,
        bookmark-time: bookmark-time,
        suspicious: suspicious,
        honesty-score: honesty-score,
        created-at: current-height
      })
    
    ;; Link bookmark to engagement
    (map-set bookmark-engagement
      { bookmark-reference: bookmark-reference }
      { engagement-id: new-engagement-id })
    
    ;; Add to user's engagement list
    (let ((user-index (increment-user-engagement-count sender)))
      (map-set user-engagements
        { user: sender, index: (- user-index u1) }
        { engagement-id: new-engagement-id }))
    
    ;; Update global statistics
    (var-set total-engagements (+ (var-get total-engagements) u1))
    (if suspicious
      (var-set suspicious-engagements (+ (var-get suspicious-engagements) u1))
      true)
    (if clapped
      (var-set total-claps (+ (var-get total-claps) u1))
      true)
    (if (and clapped (not actually-read))
      (var-set unread-claps (+ (var-get unread-claps) u1))
      true)
    
    ;; Update user statistics
    (update-user-stats sender clapped actually-read suspicious honesty-score current-height)
    
    (ok {
      engagement-id: new-engagement-id,
      suspicious: suspicious,
      honesty-score: honesty-score
    }))
)

;; Quick analysis for simple clap tracking
(define-public (record-clap
    (bookmark-reference uint)
    (actually-read bool))
  (let (
    (current-height u0)
  )
    (analyze-engagement
      bookmark-reference
      true
      actually-read
      (if actually-read min-read-time u5)
      (if (> current-height u10) (- current-height u10) u0)))
)

;; Record reading without clapping
(define-public (record-read
    (bookmark-reference uint)
    (time-spent uint))
  (let (
    (current-height u0)
  )
    (analyze-engagement
      bookmark-reference
      false
      true
      time-spent
      (if (> current-height time-spent) (- current-height time-spent) u0)))
)

;; read only functions
;;

;; Get engagement record
(define-read-only (get-engagement (engagement-id uint))
  (map-get? engagement-records { engagement-id: engagement-id })
)

;; Get engagement by bookmark reference
(define-read-only (get-bookmark-engagement (bookmark-reference uint))
  (match (map-get? bookmark-engagement { bookmark-reference: bookmark-reference })
    entry (map-get? engagement-records { engagement-id: (get engagement-id entry) })
    none)
)

;; Get user's engagement at index
(define-read-only (get-user-engagement-at-index (user principal) (index uint))
  (match (map-get? user-engagements { user: user, index: index })
    entry (map-get? engagement-records { engagement-id: (get engagement-id entry) })
    none)
)

;; Get user engagement statistics
(define-read-only (get-user-stats (user principal))
  (map-get? user-engagement-stats { user: user })
)

;; Get user's total engagement count
(define-read-only (get-user-engagement-count (user principal))
  (ok (get-user-engagement-count-internal user))
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-engagements: (var-get total-engagements),
    suspicious-engagements: (var-get suspicious-engagements),
    total-claps: (var-get total-claps),
    unread-claps: (var-get unread-claps),
    suspicious-percentage: (if (> (var-get total-engagements) u0)
      (/ (* (var-get suspicious-engagements) u100) (var-get total-engagements))
      u0),
    unread-clap-percentage: (if (> (var-get total-claps) u0)
      (/ (* (var-get unread-claps) u100) (var-get total-claps))
      u0)
  })
)

;; Check if user's honesty score is acceptable
(define-read-only (is-honest-reader (user principal))
  (match (map-get? user-engagement-stats { user: user })
    stats (ok (>= (get average-honesty-score stats) honesty-threshold))
    (ok true)) ;; No data means innocent until proven guilty
)

;; Calculate read-to-clap ratio for user
(define-read-only (get-user-read-clap-ratio (user principal))
  (match (map-get? user-engagement-stats { user: user })
    stats (ok (if (> (get total-claps stats) u0)
      (/ (* (- (get total-claps stats) (get unread-claps stats)) u100) (get total-claps stats))
      u100))
    (ok u100))
)

