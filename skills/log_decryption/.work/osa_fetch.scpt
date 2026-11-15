tell application "Safari"
  set theTab to missing value
  repeat with w in windows
    repeat with t in tabs of w
      try
        if (URL of t) contains "feedback.pt.xiaomi.com" then set theTab to t
      end try
    end repeat
    if theTab is not missing value then exit repeat
  end repeat
  if theTab is missing value then return "ERR: no feedback.pt.xiaomi.com tab (login + open any feedback.pt page)"
  set r to (do JavaScript "(function(){var body=JSON.stringify({0:'BYFSqvZMpSdb6HkiBUAhgdyuvtfKd71TNX+a0hmkTOM7UVShSRRWGzGp16yOminKkTxRvvxYC6b07RS1KM31eGNeh+yaol9h7qVQzoyQJNDT0JoYVWtOa7g/e5mwfUJkL7wVfMFxOlTZuRLJHOB8DOjdDUbqWHDjZBKB0xBh+u4=',1:'kEmBfwZViYkhoPfbMFweBbpUvlIo9GxSl0yWefBAtKL6ulLzfxXnDdemUr1t95P+/wTn/9WCtCARWY/VYy3ne9bXVjUuIIsSwhJNptsJ9CgSivoHX6fC8H9Cc17JysCtCttx0LhhdQ3w8PgeGeGC7x4RXTi9k+3unx7xHgNctWo=',2:'EAjRiauAClYLz7z6ZjiKfxD2rqjza7yHceS1WNAHa/N41I3bhgzlHD7DRpENIzbPeF6/D67uVOewxHmDaz++8qtH/h3Znp+Rheo4Ws9f5XK7cphjYalaJ9urd0bpGEK0eMVi6F3Y9O3z0N9GEm68hytGGkutXYcfn1t9ShmPX/o='});var xhr=new XMLHttpRequest();xhr.open('POST','/log/decrypt/wear/decryptLogKeys',false);xhr.setRequestHeader('Content-Type','application/json');xhr.withCredentials=true;try{xhr.send(body);}catch(e){return 'ERR:'+String(e)+':'+xhr.status;}return xhr.responseText;})()" in theTab)
  return r
end tell
