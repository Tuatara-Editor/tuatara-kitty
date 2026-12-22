;;;; test/bench.lisp --- The kitty package's speed benchmarks, run by Tuatara's speed harness.
;;;; Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
;;;;
;;;; Run with the package loaded and Tuatara's test system, by the speed
;;;; harness (speed-env.sh TREE REPOSITORY), which gives the SPEED-...
;;;; functions used here. No kitty is started and no program run: kitty's
;;;; answers (its window list, a window's text with its colours) are made up
;;;; in memory and given in place of the program's output (KITTY-CALL), so
;;;; what is measured is the package's own work on the editor's side. The
;;;; package draws no picture: kitty does, in its own window, outside the
;;;; editor. Measured: the package loaded from source and from its compiled
;;;; files; a window's text of 2,000 to 200,000 lines read into a buffer, the
;;;; window asked among many; keys while it is read; frames and pages in that
;;;; buffer; a line and a selection typed into a window; the processor at
;;;; rest. Each figure is a SPEED line beside its budget, with OVER past it.

(in-package #:tuatara.tests)

(defparameter *kitty-bench-root*
  (merge-pathnames "../" (make-pathname :name nil :type nil :defaults *load-truename*))
  "The directory of the kitty package.")

(defvar *kitty-bench-text* ""
  "What the made-up kitty gives as a window's text.")

(defvar *kitty-bench-windows* 1
  "How many windows the made-up kitty lists.")

(defvar *kitty-bench-sent* '()
  "What was given to the made-up kitty to type, newest first.")

(defun kitty-bench-ansi-text (lines)
  "LINES lines of what a shell's scrollback holds, each a prompt, a command and its output in colours."
  (with-output-to-string (out)
    (dotimes (k lines)
      (format out "~c[1;32muser@host~c[0m:~c[1;34m~~/src/project~c[0m$ make test -j ~d --verbose ~c[1;31merror~c[0m: ~
                   something failed in file-~d.c at line ~d, ~c[33mwarning~c[0m: unused~%"
              #\Escape #\Escape #\Escape #\Escape (mod k 16) #\Escape #\Escape (mod k 97) k #\Escape #\Escape))))

(defun kitty-bench-listing (windows)
  "What kitty's ls answers for WINDOWS windows in one tab, as JSON text."
  (with-output-to-string (out)
    (format out "[{\"id\": 1, \"tabs\": [{\"windows\": [")
    (dotimes (k windows)
      (format out "~:[, ~;~]{\"id\": ~d, \"title\": \"shell ~d: make test\", \"cwd\": \"/home/user/src/project-~d\", ~
                   \"is_focused\": false, \"pid\": ~d, \"cmdline\": [\"bash\"], \"env\": {\"HOME\": \"/home/user\"}, ~
                   \"foreground_processes\": []}"
              (zerop k) (+ 2 k) k k (+ 1000 k)))
    (format out "]}]}]")))

(defun kitty-bench-call (socket arguments &key input)
  "What the made-up kitty answers to ARGUMENTS: its windows, a window's text, or nothing to a window's typing,
which is kept in *KITTY-BENCH-SENT*."
  (declare (ignore socket))
  (let ((command (first arguments)))
    (cond ((equal command "ls") (values (kitty-bench-listing *kitty-bench-windows*) t))
          ((equal command "get-text") (values *kitty-bench-text* t))
          ((equal command "send-text") (push input *kitty-bench-sent*) (values "" t))
          (t (values "" t)))))

(defun kitty-bench-verdict (figure budget)
  "OVER when FIGURE is past BUDGET, else empty."
  (if (> figure budget) "  OVER" ""))

(defun kitty-bench-keys (label box ms-budget &key (p95-budget ms-budget) (kib-budget 64))
  "Print the keys timed in BOX under LABEL: the slowest in MS-BUDGET, the 95th percentile in P95-BUDGET, KiB a key
in KIB-BUDGET, no wait on the editor's thread."
  (destructuring-bind (&key count p95 max kib waits &allow-other-keys) (speed-summary (car box))
    (speed-report (format nil "kitty ~a" label) (car box))
    (format t "~&SPEED   budget: max ~d ms~a, p95 ~d ms~a, ~d KiB~a, no wait~a~@[ (only ~d keys)~]~%" ms-budget
            (kitty-bench-verdict max ms-budget) p95-budget (kitty-bench-verdict p95 p95-budget) kib-budget
            (kitty-bench-verdict kib kib-budget) (if waits "  OVER" "") (and (< count 3) count))))

(defun kitty-bench-set (lines windows)
  "Have the made-up kitty hold LINES lines of text and list WINDOWS windows."
  (setf *kitty-bench-text* (kitty-bench-ansi-text lines) *kitty-bench-windows* windows)
  (sb-ext:gc :full t))

(defun kitty-bench-read-steps (lines windows box)
  "RUN-KEYS' steps reading a window's text of LINES lines among WINDOWS windows with kitty-fetch, the key and its
frame timed into BOX; with several windows the first is chosen by RET. The buffer is killed after."
  (append (list (lambda () (kitty-bench-set lines windows)) :tick)
          (speed-key-steps (list (if (> windows 1) "M-x k i t t y - f e t c h RET RET" "M-x k i t t y - f e t c h RET")) box)
          (list (lambda ()
                  (let ((buffer (tuatara.buffer:find-buffer "*kitty: shell 2: make test*")))
                    (when buffer (tuatara.buffer:kill-buffer buffer))))
                :tick)))

(defun kitty-bench-lines (octets)
  "A text of about OCTETS letters in lines of 79."
  (with-output-to-string (out)
    (loop repeat (ceiling octets 80)
          do (write-string (make-string 79 :initial-element #\a) out) (terpri out))))

(defun kitty-bench-selected-buffer (name octets)
  "Make the buffer NAME holding OCTETS letters, all of them selected."
  (let ((buffer (tuatara.buffer:make-buffer name :text (kitty-bench-lines octets))))
    (setf (tuatara.buffer:buffer-mark buffer) 0
          (tuatara.buffer:buffer-point buffer) octets
          (tuatara.buffer:buffer-mark-active-p buffer) t)))

(defun kitty-bench-steps ()
  "The steps of the session (RUN-KEYS), each phase printing its SPEED lines."
  (let ((reads (loop for lines in '(2000 20000 200000) collect (list lines (list nil))))
        (choose (list nil)) (during (list nil)) (frames (list nil)) (pages (list nil)) (again (list nil))
        (line-sent (list nil)) (small-sent (list nil)) (large-sent (list nil)))
    (flet ((work (function) (list function :tick))
           (alternate (n a b) (loop for k below n collect (if (evenp k) a b))))
      (append
       ;; a window's text read, by its size
       (loop for (lines box) in reads
             append (kitty-bench-read-steps lines 1 box))
       (work (lambda ()
               (loop for (lines box) in reads
                     do (kitty-bench-keys (format nil "window text read, ~:d lines" lines) box 16 :kib-budget 100000))))
       ;; the window asked among many: the question's candidates made and shown
       (work (lambda () (kitty-bench-set 100 300)))
       (speed-key-steps '("M-x k i t t y - f e t c h RET") choose)
       (speed-key-steps (alternate 20 "C-n" "C-p") during)
       (list "C-g" :tick)
       (work (lambda ()
               (kitty-bench-keys "which of 300 windows asked (M-x typed too)" choose 16 :kib-budget 4096)
               (kitty-bench-keys "keys in that question (C-n C-p)" during 8 :kib-budget 256)))
       ;; frames and pages in the text read
       (work (lambda () (kitty-bench-set 20000 1)))
       (list "M-x k i t t y - f e t c h RET" :tick "M-<" :tick)
       (speed-key-steps (alternate 40 "C-n" "C-p") frames)
       (speed-key-steps (alternate 20 "C-v" "M-v") pages)
       (speed-key-steps '("g") again)
       (work (lambda ()
               (kitty-bench-keys "frames in the text read (C-n C-p)" frames 8)
               (kitty-bench-keys "pages in the text read (C-v M-v)" pages 8 :kib-budget 200)
               (kitty-bench-keys "text read again (g)" again 16 :kib-budget 100000)))
       ;; a line and a selection typed into a window
       (work (lambda () (kitty-bench-set 10 1)
               (tuatara.buffer:make-buffer "bench-line" :text (format nil "echo a line, typed into a window~%"))
               (kitty-bench-selected-buffer "bench-small" 10000)
               (kitty-bench-selected-buffer "bench-large" (* 1024 1024))))
       (list "C-x b b e n c h - l i n e RET" :tick)
       (speed-key-steps '("M-< M-x k i t t y - s e n d RET") line-sent)
       (list "C-x b b e n c h - s m a l l RET" :tick)
       (speed-key-steps '("M-x k i t t y - s e n d RET") small-sent)
       (list "C-x b b e n c h - l a r g e RET" :tick)
       (speed-key-steps '("M-x k i t t y - s e n d RET") large-sent)
       (work (lambda ()
               (kitty-bench-keys "a line typed into a window (M-x typed too)" line-sent 16 :kib-budget 2048)
               (kitty-bench-keys "10 KB selection typed into a window (M-x typed too)" small-sent 16 :kib-budget 2048)
               (kitty-bench-keys "1 MB selection typed into a window" large-sent 16 :kib-budget 8192)))
       ;; the processor at rest
       (work (lambda ()
               (sleep 2)
               (multiple-value-bind (rows total) (speed-cpu-at-rest 10)
                 (format t "~&SPEED kitty at rest over 10 s: ~,2f % of a processor~a~%" total
                         (kitty-bench-verdict total 0))
                 (loop for (name tid percent) in rows repeat 8
                       do (format t "~&SPEED   ~a (~d) ~,2f %~%" name tid percent)))))))))

(defun kitty-bench-parts ()
  "Print what the parts of reading a window's text cost for 2,000 and 20,000 lines: Tuatara's ANSI-PIECES and
PIECES-TEXT, and the package's own work on the window list."
  (dolist (lines '(2000 20000))
    (let* ((text (string-right-trim '(#\Space #\Newline) (kitty-bench-ansi-text lines))) (pieces nil))
      (flet ((line (what function)
               (multiple-value-bind (ms kib)
                   (progn (sb-ext:gc :full t)
                          (let ((t0 (tuatara.bench::monotonic-seconds)) (b0 (tuatara.bench::bytes-consed)))
                            (funcall function)
                            (values (speed-ms t0) (round (- (tuatara.bench::bytes-consed) b0) 1024))))
                 (format t "~&SPEED kitty ~a, ~:d lines: ~,1f ms, ~:d KiB~%" what lines ms kib))))
        (line "ansi-pieces" (lambda () (setf pieces (tuatara:ansi-pieces text))))
        (line "pieces-text" (lambda () (tuatara:pieces-text pieces)))))
    (let ((text (kitty-bench-lines (* 50 lines))))
      (sb-ext:gc :full t)
      (let ((t0 (tuatara.bench::monotonic-seconds)))
        (kitty::kitty-sendable-p text)
        (format t "~&SPEED kitty sendable-p of ~:d characters: ~,2f ms~%" (length text) (speed-ms t0))))))

(defun kitty-bench-listings ()
  "Print the milliseconds KITTY-LISTED-WINDOWS takes to read the answer of kitty's ls for 1, 50 and 500 windows."
  (dolist (windows '(1 50 500))
    (let ((listing (kitty-bench-listing windows)))
      (sb-ext:gc :full t)
      (let ((t0 (tuatara.bench::monotonic-seconds)) (b0 (tuatara.bench::bytes-consed)))
        (kitty::kitty-listed-windows listing nil)
        (format t "~&SPEED kitty window list of ~d windows read: ~,2f ms, ~:d KiB (budget 16 ms~a)~%" windows
                (speed-ms t0) (round (- (tuatara.bench::bytes-consed) b0) 1024)
                (kitty-bench-verdict (speed-ms t0) 16))))))

(defun kitty-bench-run ()
  "Run the session with the made-up kitty in place of the program."
  (let ((kept (fdefinition 'kitty::kitty-call)) (kitty::*kitty-socket* "unix:/nowhere/tuatara-kitty-bench")
        (kitty::*kitty-window* nil) (*kitty-bench-sent* '()))
    (setf (fdefinition 'kitty::kitty-call) #'kitty-bench-call)
    (unwind-protect
         (run-keys (kitty-bench-steps) :text (format nil "echo a~%") :width 160 :height 50 :keep-history nil)
      (setf (fdefinition 'kitty::kitty-call) kept))))

(let ((*print-right-margin* 100000))
  (speed-load-times "kitty" *kitty-bench-root*)
  (kitty-bench-listings)
  (kitty-bench-parts)
  (kitty-bench-run))
