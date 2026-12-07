;;;; kitty.lisp --- kitty windows the editor opens, reads and types into: M-x kitty.
;;;; Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.
;;;; Needs: Tuatara 0.90.52
;;;;
;;;; A package, not part of the editor: loaded by (load-package "kitty") in
;;;; the init file.
;;;;
;;;; A kitty window is one of a kitty the editor starts itself, never your own
;;;; kitty: drawn by the graphics card, with kitty's ligatures and pictures.
;;;; The editor talks to it over a socket of its own in a directory only you
;;;; may enter, and only there: kitty takes no request over a terminal
;;;; (allow_remote_control socket-only, given on its command line, which no
;;;; configuration file can undo), so a program run in it, or a file shown in
;;;; it, cannot steer it. Its looks are your kitty.conf, then
;;;; ~/.config/tuatara/kitty.conf over it. The text of a window comes into a
;;;; buffer with its colours, to move through, select, search and copy as any
;;;; text; a line or a selection goes to it as if typed. A window runs only
;;;; what you type there. A program you run in it runs as you, and like any
;;;; such program may reach the socket; what a window only shows (a file's
;;;; escape sequences) cannot.

(defpackage #:kitty
  (:use #:cl #:tuatara)
  (:documentation "kitty windows the editor opens, reads and types into: M-x kitty."))

(in-package #:kitty)

(defparameter *kitten-install* "kitty 0.28 or later has it"
  "How to install kitten, which sends kitty its commands.")

(declare-package-needs
 `("kitten" "sends kitty its commands" :required t :install ,*kitten-install*))

(define-package-setting *kitty-program* "kitty"
  "The kitty program \\[kitty] opens windows of.
Set it in the init file after the package is loaded.
- a name: looked for on the PATH.
- a path from / or ~ (your home directory): that program; a relative path is
  refused."
  :values string)

(defparameter *kitty-launcher*
  (package-file "tuatara-kitty")
  "The program that starts a kitty of the editor's own (tuatara-kitty, in the
package's directory), for \\[kitty] and for Tuatara itself in such a kitty.")

(defvar *kitty-socket* nil
  "The socket of the kitty the editor started, unix:PATH, while it may run; NIL
before.")

(defparameter *kitty-start-arguments* '()
  "Options given first to the launcher (*KITTY-LAUNCHER*) when \\[kitty] starts a
kitty: none as standard; (\"--hidden\") starts it unseen.")

(defvar *kitty-window* nil
  "The kitty window (its identifier) \\[kitty-text] and \\[kitty-input] took last.")

(defparameter *kitty-seconds* 5
  "How long a request to kitty may take before it is given up.")

(defun kitten-program (&optional why)
  "The kitten program, or an error saying how to install it, and WHY, when
given, what is not done without it."
  (or (find-program "kitten") (program-missing "kitten" :install *kitten-install* :why why)))

(defun kitty-call (socket arguments &key input)
  "Run kitten @ ARGUMENTS against the kitty at SOCKET, INPUT given on its
standard input; its output as a string, and as a second value true when it
went well. At most *KITTY-SECONDS*; for a command the editor keeps reading
keys meanwhile, \\`C-g' giving up."
  (let ((kitten (kitten-program)))
    (program-output (list* kitten "@" "--to" socket arguments)
                    :input input :seconds *kitty-seconds*
                    :wait (lambda (thread seconds)
                            (wait-interruptibly thread :message "Waiting for kitty..." :seconds seconds)))))

(defun kitty-listing (socket)
  "What the kitty at SOCKET answers when asked for its windows (JSON text), or
NIL when there is no SOCKET or it does not answer."
  (and socket
       (multiple-value-bind (listing ok) (ignore-errors (kitty-call socket '("ls")))
         (and ok listing))))

(defun kitty-alive-p (socket)
  "True when the kitty at SOCKET answers."
  (and (kitty-listing socket) t))

(defun kitty-socket ()
  "The socket of a kitty the editor started that answers: the one it runs in,
else the one it opened; NIL when there is none. Its answer when asked for its
windows (KITTY-LISTING) is a second value."
  (let ((here (kitty-socket-of-environment)))
    (loop for socket in (list here *kitty-socket*)
          do (let ((listing (kitty-listing socket)))
               (when listing (return (values socket listing)))))))

(defun kitty-launcher-socket-directory ()
  "Where the launcher (*KITTY-LAUNCHER*), started by itself where there is no
runtime directory, makes its socket: tuatara/kitty/ of $XDG_CACHE_HOME, else
of ~/.cache; NIL when neither is set."
  (let ((cache (own-variable "XDG_CACHE_HOME")) (home (own-variable "HOME")))
    (cond ((and cache (plusp (length cache))) (path-join (slash-ended cache) "tuatara/kitty/"))
          ((and home (plusp (length home))) (path-join (slash-ended home) ".cache/tuatara/kitty/")))))

(defun kitty-socket-directories ()
  "The directories the sockets of the editor's own kittys are made in, each
one only you may enter: your runtime directory, when there is one, and kitty/
of the cache directory, and the launcher's own (KITTY-LAUNCHER-SOCKET-DIRECTORY)
when the cache directory is set elsewhere, kept for you alone; a launcher's
directory that is someone else's is left out."
  (let ((runtime (own-variable "XDG_RUNTIME_DIR"))
        (cache (private-cache-directory "kitty/"))
        (launcher (kitty-launcher-socket-directory)))
    (append (and runtime (plusp (length runtime)) (list (slash-ended runtime)))
            (list cache)
            (and launcher (not (string= launcher cache)) (eq (path-kind launcher :follow nil) :directory)
                 (ignore-errors (list (ensure-private-directory launcher)))))))

(defun kitty-new-socket ()
  "A new socket for a kitty of the editor's own, its name random: unix:PATH,
in your runtime directory, else, when there is none, in kitty/ of the cache
directory; either a directory only you may enter."
  (format nil "unix:~atuatara-kitty-~a" (first (kitty-socket-directories)) (random-name)))

(defun kitty-socket-of-environment ()
  "The socket of the kitty the editor runs in, when that is one of its own
\(\\[kitty] there opens a window beside the editor's); else NIL. Working
through a daemon, that is the kitty the client you work from runs in. Only a
socket the editor could have made counts: one named tuatara-kitty-... in a
directory of KITTY-SOCKET-DIRECTORIES, where no one else can put one."
  (let* ((listen (program-variable "KITTY_LISTEN_ON"))
         (path (and listen (uiop:string-prefix-p "unix:" listen) (subseq listen (length "unix:")))))
    (and path
         (uiop:string-prefix-p "tuatara-kitty-" (subseq path (length (parent-path path))))
         (member (parent-path path) (kitty-socket-directories) :test #'string=)
         (eq (path-kind path :follow nil) :socket)
         listen)))

(defun kitty-program (&optional why)
  "The kitty program, or an error when it is not installed, saying WHY, when
given, what is not done without it, or when *KITTY-PROGRAM* is a path that
cannot be taken, saying why not (USER-PROGRAM-PATH)."
  (or (user-program-path *kitty-program* :setting '*kitty-program*) (program-missing *kitty-program* :why why)))

(defun kitty-health-words ()
  "What opens kitty windows here, as \\[check-health] says it: the program
*KITTY-PROGRAM* names."
  (let ((program (user-program-path *kitty-program*)))
    (program-health-words "kitty windows" (and program (abbreviated-path program)) "install kitty" :how nil)))

(pushnew 'kitty-health-words *health-decoder-functions*)

(defun kitty-start (directory)
  "Start a kitty of the editor's own with its first window in DIRECTORY,
listening on a new socket (KITTY-NEW-SOCKET); wait for it to answer, at
most *KITTY-SECONDS*. Returns its socket."
  (let* ((program (kitty-program)) (socket (kitty-new-socket))
         (path (subseq socket (length "unix:")))
         (deadline (deadline-in *kitty-seconds*)))
    (start-detached (native *kitty-launcher*)
                    (append *kitty-start-arguments* (list "--program" program "--shell" directory socket))
                    :label "kitty")
    ;; its socket's file is there once it listens
    (wait-until-interruptibly (lambda () (or (path-stamp path) (deadline-passed-p deadline)))
                              :message "Starting kitty...")
    (unless (kitty-alive-p socket) (refuse "kitty did not start (~a)" program))
    (setf *kitty-socket* socket)))

(define-command kitty (:cursors :once)
  "Open a kitty window in the current buffer's directory: a window of a kitty
the editor starts itself, with your shell (beside the editor's window when the
editor runs in such a kitty, started with the package's tuatara-kitty). Your
kitty.conf gives its looks, and ~/.config/tuatara/kitty.conf over it; the
editor alone can steer it, over a socket of its own. \\[kitty-text] brings its
text here, \\[kitty-input] types a line or the selection into it."
  (let ((directory (native (buffer-directory (current-buffer)))))
    (kitty-program "no window to open")
    (kitten-program "no window to open")
    (let ((here (kitty-socket-of-environment)) (socket (values (kitty-socket))))
      (cond ((and socket (equal socket here))
             (kitty-call socket (list "launch" "--type=window" "--location=vsplit" "--cwd" directory)))
            (socket
             (kitty-call socket (list "launch" "--type=os-window" "--cwd" directory)))
            (t (kitty-start directory)))
      (message "kitty opened in ~a" (abbreviated-path directory)))))

(defun kitty-one-line (text)
  "TEXT, a title or a directory kitty names, on one line with no control
characters; the empty string when kitty names none."
  (if text (one-line (princ-to-string text)) ""))

(defun kitty-listed-windows (listing own)
  "The windows LISTING, what kitty's ls answers (JSON text), names, each a list
of the window identifier (ID), TITLE and DIRECTORY, the window OWN (an ID, or
NIL) left out."
  (loop for os-window across (json-items (json-read listing))
        append (loop for tab across (json-items os-window "tabs")
                     append (loop for window across (json-items tab "windows")
                                  for id = (json-get window "id")
                                  unless (eql id own)
                                  collect (list id (kitty-one-line (json-get window "title"))
                                                (kitty-one-line (json-get window "cwd")))))))

(defun kitty-windows (listing)
  "The windows LISTING, a kitty's answer when asked for them (KITTY-LISTING),
names, each a list of the window identifier (ID), TITLE and DIRECTORY, the
editor's own window (when it runs there) left out."
  (kitty-listed-windows listing
                        (let ((id (program-variable "KITTY_WINDOW_ID")))
                          (and id (kitty-socket-of-environment) (ignore-errors (parse-integer id))))))

(defun read-kitty-window (listing prompt)
  "A window LISTING, a kitty's answer when asked for its windows, names, a
list of its identifier (ID), TITLE and DIRECTORY: the only one, else the one
chosen with PROMPT (the last taken offered first)."
  (let* ((windows (kitty-windows listing))
         (window (cond ((null windows) (refuse "The kitty has no window open"))
                       ((null (rest windows)) (first windows))
                       (t (let ((last (find *kitty-window* windows :key #'first)))
                            (completing-read-value prompt (mapcar (lambda (w)
                                                              (make-candidate (second w)
                                                                              :annotation (third w) :value w))
                                                            (if last (cons last (remove last windows)) windows))
                                             :require-match t :keep-order t))))))
    (setf *kitty-window* (first window))
    window))

(defun kitty-socket-or-error ()
  "The socket of the editor's kitty, or an error saying there is none; its
answer when asked for its windows (KITTY-LISTING) a second value."
  (multiple-value-bind (socket listing) (kitty-socket)
    (if socket
        (values socket listing)
        (refuse "No kitty of the editor's is open: \\[kitty] opens one"))))

;;; Colours: a window's text with its SGR colours as faces (ANSI-PIECES, the editor's own)

(define-major-mode kitty-text-mode special-mode
  "A kitty window's text as it was read, its colours kept, to move through,
select, search and copy: \\<kitty-text-mode>\\[revert-buffer] reads it again."
  :lighter "kitty" :interactive nil)

(define-command kitty-text (:cursors :once)
  "Bring the text of a kitty window the editor opened (\\[kitty]) into a buffer,
all of it, the scrollback too, with its colours: to move through, select,
search and copy as any text. Asked which window when there are several.
\\<kitty-text-mode>\\[revert-buffer] there reads it again."
  (multiple-value-bind (socket listing) (kitty-socket-or-error)
    (let* ((window (read-kitty-window listing "Text of the kitty window: "))
           (id (first window))
           (title (second window))
           (buffer (buffer-in-mode (format nil "*kitty: ~a*" title) 'kitty-text-mode)))
      (render-pieces buffer (lambda ()
                              (multiple-value-bind (text ok)
                                  (kitty-call socket (list "get-text" "--match" (format nil "id:~d" id)
                                                           "--extent" "all" "--ansi"))
                                (if ok
                                    (ansi-pieces (string-right-trim '(#\Space #\Newline) text))
                                    (list "The kitty window is no longer open."))))
                     :point :start)
      (setf (buffer-point buffer) (buffer-size buffer))
      (show-buffer buffer))))

(defun kitty-sendable-p (text)
  "True when TEXT may be typed into a kitty window as it is shown: it holds no
control character but tab and newline, so no carriage return, escape, delete
or C1 control (a code from 128 to 159) that would make the shell run other
than the text shown."
  (notany (lambda (c) (and (control-code-p (char-code c)) (not (member c '(#\Tab #\Newline))))) text))

(define-command kitty-input (:cursors :once)
  "Type into a kitty window the editor opened (\\[kitty]) the selection, or
without one the line point is on and a return, so that the shell runs it.
Asked which window when there are several."
  (multiple-value-bind (socket listing) (kitty-socket-or-error)
    (let* ((buffer (current-buffer))
           (selected (selected-region buffer))
           (text (if selected
                     (buffer-string buffer :start (first selected) :end (second selected))
                     (buffer-line-text buffer (buffer-line-start buffer (buffer-point buffer))))))
      (unless (kitty-sendable-p text)
        (refuse "The ~:[line~;selection~] holds control characters: not sent" selected))
      (let ((id (first (read-kitty-window listing "Type into the kitty window: "))))
        (flet ((send (text &rest options)
                 (nth-value 1 (kitty-call socket (append (list "send-text" "--match" (format nil "id:~d" id))
                                                         options
                                                         (list "--stdin"))
                                          :input text))))
          ;; pasted, so that its lines are not run one by one; then a return of its own for the line
          (if (and (send text "--bracketed-paste=auto") (or selected (send (string #\Return))))
              (message "Typed into the kitty window")
              (message "The kitty window took nothing: is it still open?")))))))
