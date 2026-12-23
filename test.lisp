;;;; test.lisp --- The kitty package: windows the editor opens, reads and types into.
;;;; Copyright (C) 2026 Michael A Jones.  GPL-3.0-or-later; see LICENSE.

(in-package #:tuatara.tests)

(define-test kitty
  :description "The kitty package: the windows kitty lists, a window's text with its colours as faces, and a kitty of the editor's own opened, typed into and read, which takes no request over its terminal.")

(define-test (kitty windows-listed)
  ;; what kitty's ls answers: its windows in each tab of each of its windows, the editor's own left out
  (let ((listing "[{\"id\": 1, \"tabs\": [{\"windows\": [{\"id\": 1, \"title\": \"edit\", \"cwd\": \"/a\"},
                                                     {\"id\": 2, \"title\": \"sh \\u00e9\", \"cwd\": \"/b\"}]}]},
                   {\"id\": 2, \"tabs\": []}]"))
      (is equal '((1 "edit" "/a") (2 "sh é" "/b")) (kitty::kitty-listed-windows listing nil))
      (is equal '((2 "sh é" "/b")) (kitty::kitty-listed-windows listing 1))
      (is equal '() (kitty::kitty-listed-windows "[]" nil))))

(define-test (kitty titles-on-one-line)
  ;; a window's title is set by what runs in it: its line breaks and controls never reach a question
  (let ((offered nil))
    (sb-int:encapsulate 'kitty::kitty-windows 'titled
                        (lambda (function socket)
                          (declare (ignore function socket))
                          (kitty::kitty-listed-windows
                           (format nil "[{\"tabs\": [{\"windows\": [{\"id\": 1, \"title\": \"sh\\ninjected\\u001b[2J\",
                                                                   \"cwd\": \"/a\\n\\u001b[2Jb\"},
                                                                  {\"id\": 2, \"title\": \"edit\", \"cwd\": \"/b\"}]}]}]")
                           nil)))
    (sb-int:encapsulate 'tuatara:completing-read 'titled
                        (lambda (function prompt candidates &rest keys)
                          (declare (ignore function prompt keys))
                          (setf offered (mapcar (lambda (c) (list (tuatara.command:candidate-string c)
                                                                  (tuatara.command:candidate-annotation c)))
                                                candidates))
                          nil))
    (unwind-protect (kitty::read-kitty-window "/nowhere" "Window: ")
      (sb-int:unencapsulate 'kitty::kitty-windows 'titled)
      (sb-int:unencapsulate 'tuatara:completing-read 'titled))
    (is equal '("edit" "/b") (second offered))
    (dolist (text (first offered))
      (false (find-if (lambda (c) (< (char-code c) 32)) text) "~s" text))))

(define-test (kitty program-from-the-setting)
  ;; the program the setting names is the one used and the one self-check says, a path as it is
  (let ((kitty::*kitty-program* "/bin/sh"))
    (is string= "/bin/sh" (kitty::kitty-program))
    (true (search "kitty windows by /bin/sh" (kitty::kitty-self-check-words))))
  (let ((kitty::*kitty-program* "/no/such/kitty"))
    (true (search "kitty windows by none: install kitty" (kitty::kitty-self-check-words)))
    (fail (kitty::kitty-program)))
  ;; a relative path would be whatever file of that name stands where the editor is: never taken
  (let ((kitty::*kitty-program* "./kitty"))
    (true (search "a relative path: set it" (handler-case (progn (kitty::kitty-program) "")
                                               (error (e) (princ-to-string e)))))))

(define-test (kitty window-chosen-by-its-title-typed)
  ;; a title typed whole and taken as typed gives its window, as one chosen among the candidates does
  (sb-int:encapsulate 'tuatara:completing-read 'typed
                      (lambda (function prompt candidates &rest keys)
                        (declare (ignore function prompt candidates keys))
                        "edit"))
  (unwind-protect
       (let ((kitty::*kitty-window* nil))
         (is equal '(2 "edit" "/b")
             (kitty::read-kitty-window "[{\"tabs\": [{\"windows\": [{\"id\": 1, \"title\": \"sh\", \"cwd\": \"/a\"},
                                                              {\"id\": 2, \"title\": \"edit\", \"cwd\": \"/b\"}]}]}]"
                                       "Window: "))
         (is eql 2 kitty::*kitty-window*))
    (sb-int:unencapsulate 'tuatara:completing-read 'typed)))

(define-test (kitty launcher-directory-trusted-beside-a-cache-set-elsewhere)
  ;; with the cache directory set elsewhere, the launcher's own directory is still one the editor trusts, kept
  ;; for you alone; it is not made when the launcher has not made it
  (with-test-directory (dir)
    (let ((cache (concatenate 'string (tuatara.io:native dir) "cache/"))
          (launcher (concatenate 'string (tuatara.io:native dir) "cache/tuatara/kitty/")))
      (with-environment-variable ("XDG_CACHE_HOME" cache)
        (progv (list (find-symbol "*CACHE-DIRECTORY*" :tuatara.io))
            (list (concatenate 'string (tuatara.io:native dir) "elsewhere/"))
          (false (member launcher (kitty::kitty-socket-directories) :test #'string=))
          (false (tuatara.io:path-stamp launcher))
          (ensure-directories-exist launcher)
          (sb-posix:chmod launcher #o755)
          (true (member launcher (kitty::kitty-socket-directories) :test #'string=))
          (is = #o700 (logand #o777 (tuatara.io:stamp-mode (tuatara.io:path-stamp launcher)))))))))

(define-test (kitty launcher-started-by-its-native-name)
  ;; a packages directory whose name holds a bracket is no pattern: the launcher is started by the name it has
  (let ((started nil) (kept (fdefinition 'tuatara:start-detached)))
    (setf (fdefinition 'tuatara:start-detached)
          (lambda (program arguments &rest keys)
            (declare (ignore arguments keys))
            (setf started program)))
    (unwind-protect
         (let ((kitty::*kitty-launcher* (uiop:parse-native-namestring "/nowhere/case [1]/tuatara-kitty"))
               (kitty::*kitty-program* "/bin/sh")
               (kitty::*kitty-seconds* 0))
           (ignore-errors (kitty::kitty-start "/nowhere/"))
           (is string= "/nowhere/case [1]/tuatara-kitty" started))
      (setf (fdefinition 'tuatara:start-detached) kept))))

(define-test (kitty ansi-colours)
  (let ((pieces (tuatara:ansi-pieces
                 (format nil "~c[31mred~c[0m plain ~c[1;38;2;255;0;0mbold~c[m~c]133;A~c\\ ~c[22;1;36mx~c[m"
                         #\Escape #\Escape #\Escape #\Escape #\Escape #\Escape #\Escape #\Escape))))
    (is string= "red plain bold x"
        (apply #'concatenate 'string (mapcar (lambda (p) (if (stringp p) p (first p))) pieces)))
    ;; red, a palette number; plain, no face; bold in #ff0000; the shell's marks (OSC 133) left out
    (is equal '("red" (:colour-fg-1)) (first pieces))
    (is equal " plain " (second pieces))
    (true (member :terminal-bold (second (third pieces))))
    (true (member :|COLOUR-FG-#FF0000| (second (third pieces))))
    ;; as a buffer shows them: faces, all of them, and no button
    (multiple-value-bind (text faces buttons) (tuatara:pieces-text pieces)
      (is string= "red plain bold x" text)
      (is equal '() buttons)
      (true (find-if (lambda (span)
                       (and (= 10 (first span)) (consp (third span)) (member :terminal-bold (third span))))
                     faces))))
  ;; colons: a curly underline, an underline's colour, a colour written 38:2::R:G:B
  (let ((pieces (tuatara:ansi-pieces
                 (format nil "~c[4:3;58:2::255:0:0mwavy~c[4:0mflat ~c[38:2::0:0:255mblue~c[0m"
                         #\Escape #\Escape #\Escape #\Escape))))
    (is equal '("wavy" (:terminal-underline)) (first pieces))
    (is equal "flat " (second pieces))
    (is equal '("blue" (:|COLOUR-FG-#0000FF|)) (third pieces)))
  ;; a colour of 24 bits taken to the nearest of 4,096: shades close together share a face
  (flet ((faces (text) (second (first (tuatara:ansi-pieces (format nil "~c[~am x" #\Escape text))))))
    (true (faces "38;2;18;52;87"))
    (is equal (faces "38;2;18;52;87") (faces "38;2;17;51;85"))))

(define-test (kitty kitty-control-characters-refused)
  ;; text with a delete, a C1 control (CSI among them), a carriage return or an escape is not typed; tab and newline are
  (true (kitty::kitty-sendable-p (format nil "ls -l~cé €~%" #\Tab)))
  (dolist (code '(127 #x9b #x80 #x9f 13 27))
    (false (kitty::kitty-sendable-p (format nil "ls /tmp/x~c" (code-char code))) "~x let through" code)))

(define-test (kitty kitty-socket-in-a-private-directory)
  ;; with no runtime directory, the socket goes in a directory only you may enter, not in /tmp
  (let ((old (uiop:getenv "XDG_RUNTIME_DIR")))
    (sb-posix:unsetenv "XDG_RUNTIME_DIR")
    (unwind-protect
         (let* ((socket (kitty::kitty-new-socket))
                (directory (tuatara.io:parent-path (subseq socket (length "unix:")))))
           (true (search "/tuatara-kitty-" socket))
           (is string= (tuatara:private-cache-directory "kitty/") directory)
           (is = #o700 (logand #o777 (tuatara.io:stamp-mode (tuatara.io:path-stamp directory)))))
      (when old (sb-posix:setenv "XDG_RUNTIME_DIR" old 1)))))

(define-test (kitty launcher-socket-in-the-trusted-cache-directory)
  ;; the launcher with no runtime directory puts its socket in kitty/ of the cache, where the editor looks, mode 700
  (with-test-directory (dir)
    (let* ((cache (namestring (merge-pathnames "cache/" dir)))
           (said (namestring (merge-pathnames "said" dir)))
           (stub (namestring (merge-pathnames "kitty-stub" dir)))
           (kitty (format nil "~atuatara/kitty" cache)))
      (alexandria:write-string-into-file (format nil "#!/bin/sh~%printf '%s\\n' \"$@\" > '~a'~%" said) stub)
      (sb-posix:chmod stub #o700)
      (uiop:run-program (list "env" "-u" "XDG_RUNTIME_DIR" (format nil "XDG_CACHE_HOME=~a" cache)
                              (format nil "XDG_CONFIG_HOME=~aconfig" (namestring dir))
                              "bash" (namestring kitty::*kitty-launcher*) "--program" stub "a.txt"))
      (let ((socket (find-if (lambda (line) (uiop:string-prefix-p "unix:" line))
                             (uiop:read-file-lines said))))
        (true (uiop:string-prefix-p (format nil "unix:~a/tuatara-kitty-" kitty) socket) "socket ~s" socket)
        (is = #o700 (logand #o777 (tuatara.io:stamp-mode (tuatara.io:path-stamp kitty))))))))

(define-test (kitty kitty-fetch-lists-windows-once)
  ;; bringing a window's text in asks kitty for its windows once, its answer also the check that it answers
  (let ((asked 0) (kept (fdefinition 'kitty::kitty-call)))
    (setf (fdefinition 'kitty::kitty-call)
          (lambda (socket arguments &key input)
            (declare (ignore socket input))
            (if (equal arguments '("ls"))
                (progn (incf asked) (values "[{\"id\": 1, \"tabs\": [{\"windows\": [{\"id\": 3, \"title\": \"sh\", \"cwd\": \"/a\"}]}]}]" t))
                (values "kea" t))))
    (unwind-protect
         (let ((kitty::*kitty-socket* "unix:/nowhere/tuatara-kitty-test") (kitty::*kitty-window* nil))
           (multiple-value-bind (f editor) (run-keys "M-x k i t t y - f e t c h RET" :text "" :width 80 :height 10)
             (declare (ignore f))
             (is string= "*kitty: sh*" (tuatara.buffer:buffer-name (session-buffer editor))))
           (is = 1 asked))
      (setf (fdefinition 'kitty::kitty-call) kept))))

(define-test (kitty kitty-send-types-the-line)
  ;; the line point is on goes to the window, then a return of its own
  (let ((sent '()) (kept (fdefinition 'kitty::kitty-call)))
    (setf (fdefinition 'kitty::kitty-call)
          (lambda (socket arguments &key input)
            (declare (ignore socket))
            (cond ((equal arguments '("ls"))
                   (values "[{\"id\": 1, \"tabs\": [{\"windows\": [{\"id\": 3, \"title\": \"sh\", \"cwd\": \"/a\"}]}]}]" t))
                  (t (push input sent) (values "" t)))))
    (unwind-protect
         (let ((kitty::*kitty-socket* "unix:/nowhere/tuatara-kitty-test") (kitty::*kitty-window* nil))
           (run-keys "M-x k i t t y - s e n d RET" :text "echo a" :width 80 :height 10)
           (is equal (list "echo a" (string #\Return)) (reverse sent)))
      (setf (fdefinition 'kitty::kitty-call) kept))))

(define-test (kitty kitty-fetch-read-aside)
  ;; a window's text is asked for and made on a job's thread, not the editor's, and is there once the job is done
  (let ((kept (fdefinition 'kitty::kitty-call)) (reader nil) (editor-thread sb-thread:*current-thread*))
    (setf (fdefinition 'kitty::kitty-call)
          (lambda (socket arguments &key input)
            (declare (ignore socket input))
            (cond ((equal arguments '("ls"))
                   (values "[{\"id\": 1, \"tabs\": [{\"windows\": [{\"id\": 3, \"title\": \"sh\", \"cwd\": \"/a\"}]}]}]" t))
                  (t (setf reader sb-thread:*current-thread*) (values (format nil "one~%two") t)))))
    (unwind-protect
         (let ((kitty::*kitty-socket* "unix:/nowhere/tuatara-kitty-test") (kitty::*kitty-window* nil))
           (multiple-value-bind (f editor)
               (run-keys (list "M-x k i t t y - f e t c h RET" (lambda () (loop repeat 500 until reader do (sleep 0.01))) :tick :tick :tick) :text "" :width 80 :height 10)
             (declare (ignore f))
             (is string= (format nil "one~%two") (tuatara.buffer:buffer-string (session-buffer editor)))
             (true reader)
             (false (eq reader editor-thread))))
      (setf (fdefinition 'kitty::kitty-call) kept))))

(defun kitty-here-p ()
  "True when kitty can be started here, hidden: it is installed and there is a display."
  (and (tuatara.io:find-program "kitty") (tuatara.io:find-program "kitten")
       (or (uiop:getenv "WAYLAND_DISPLAY") (uiop:getenv "DISPLAY"))))

(define-test (kitty kitty-opened-sent-read)
  (if (not (kitty-here-p))
      (skip "kitty cannot be started here" (true nil))
      (with-test-directory (dir)
        (let ((old (uiop:getenv "XDG_CONFIG_HOME"))
              (outside (namestring (merge-pathnames "outside.txt" dir))))
          (sb-posix:setenv "XDG_CONFIG_HOME" (namestring (merge-pathnames "config/" dir)) 1)
          (unwind-protect
                 (let ((kitty::*kitty-start-arguments* '("--hidden"))
                       (kitty::*kitty-socket* nil)
                       (kitty::*kitty-window* nil))
                 ;; opened: a kitty of the editor's own, its configuration made with examples only
                 (multiple-value-bind (f editor)
                     (run-keys "M-x k i t t y RET" :text "" :width 80 :height 10)
                   (declare (ignore editor))
                   (true (tuatara.frontend.fake:fake-frame-showing f "kitty opened in")))
                   (let ((socket kitty::*kitty-socket*))
                   (true (search "/tuatara-kitty-" socket))
                     (true (kitty::kitty-alive-p socket))
                   (true (search "Remote control is set by Tuatara"
                                (alexandria:read-file-into-string (merge-pathnames "config/tuatara/kitty.conf" dir))))
                   (unwind-protect
                        (progn
                          ;; the line point is on sent and run; a request over the terminal itself (not its
                          ;; socket) refused
                          (run-keys "M-x k i t t y - s e n d RET"
                                    :text (format nil
                                                  "echo tuatara-marker-$((6*7)); KITTY_LISTEN_ON= kitten @ ls > ~a 2>&1; echo exit=$? >> ~a"
                                                  outside outside)
                                    :width 80 :height 10)
                          (loop repeat 100
                                until (and (probe-file outside)
                                           (search "exit=" (alexandria:read-file-into-string outside)))
                                do (sleep 1/20))
                          (true (search "exit=" (alexandria:read-file-into-string outside)))
                          (false (search "exit=0" (alexandria:read-file-into-string outside)))
                          ;; its text read back, colours and all
                          (multiple-value-bind (f editor)
                              (run-keys "M-x k i t t y - f e t c h RET" :text "" :width 80 :height 10)
                            (declare (ignore f))
                            (true (search "tuatara-marker-42" (session-text editor)))
                            (true (uiop:string-prefix-p "*kitty: "
                                                        (tuatara.buffer:buffer-name (session-buffer editor))))))
                       (ignore-errors (kitty::kitty-call socket '("close-window" "--match" "all"))))))
            (if old (sb-posix:setenv "XDG_CONFIG_HOME" old 1) (sb-posix:unsetenv "XDG_CONFIG_HOME")))))))

(defun kitty-listening-socket (path)
  "A socket listening at PATH, to stand for a kitty's; close it after."
  (let ((socket (make-instance 'sb-bsd-sockets:local-socket :type :stream)))
    (sb-bsd-sockets:socket-bind socket path)
    (sb-bsd-sockets:socket-listen socket 1)
    socket))

(defmacro with-client-kitty ((listen) &body body)
  "Run BODY with LISTEN as the KITTY_LISTEN_ON of the client the editor works for."
  `(with-environment-variable ("KITTY_LISTEN_ON" nil)
     (let ((tuatara.runtime:*host* (make-instance 'listed-host
                                                  :variables (list (format nil "KITTY_LISTEN_ON=~a" ,listen)))))
       ,@body)))

(define-test (kitty kitty-of-the-client)
  ;; working through a daemon, the kitty the client runs in is the client's, not the daemon's
  (with-test-directory (dir)
    (with-environment-variable ("XDG_RUNTIME_DIR" (namestring dir))
      (let* ((path (namestring (merge-pathnames "tuatara-kitty-ab12" dir)))
             (socket (kitty-listening-socket path)))
        (unwind-protect
             (with-client-kitty ((format nil "unix:~a" path))
               (is string= (format nil "unix:~a" path) (kitty::kitty-socket-of-environment)))
          (sb-bsd-sockets:socket-close socket))))))

(define-test (kitty kitty-socket-only-of-its-own-directory)
  ;; a socket named like the editor's but elsewhere, or no socket, is not steered
  (with-test-directory (dir)
    (with-environment-variable ("XDG_RUNTIME_DIR" (namestring (merge-pathnames "runtime/" dir)))
      (ensure-directories-exist (merge-pathnames "runtime/" dir))
      (let* ((path (namestring (merge-pathnames "tuatara-kitty-ab12" dir)))
             (socket (kitty-listening-socket path))
             (plain (namestring (merge-pathnames "runtime/tuatara-kitty-cd34" dir))))
        (alexandria:write-string-into-file "" plain)
        (unwind-protect
             (progn
               (with-client-kitty ((format nil "unix:~a" path))
                 (false (kitty::kitty-socket-of-environment)))
               (with-client-kitty ((format nil "unix:~a" plain))
                 (false (kitty::kitty-socket-of-environment)))
               (with-client-kitty ("unix:/tmp/x/tuatara-kitty-ab12")
                 (false (kitty::kitty-socket-of-environment))))
          (sb-bsd-sockets:socket-close socket))))))
