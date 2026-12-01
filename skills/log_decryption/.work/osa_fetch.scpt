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
  set r to (do JavaScript "(function(){var body=JSON.stringify({0:'XykaVrWPT07rr+vcXB39GINyWeGQ3JRFDDC6rhH/eDPuPX+j25yowcjS07RmXGB5FtXveic9+69lB7+2VbgYPdEpoQK2QwSNGRUp20ym05FBO9wR596wysXhd6fXoWPxDPP9PcGSnQsw05KmucIV3BIjmyeM81Z0vHiavBYTw4A=',1:'GI4baCfq+NPbm4KEacw8oi40N/cUCy+3d9E2LjGHte4TPbf2zzFQX7ClV3Xl5gUr9InJs7M4pJFOSwGQCVnwkq118dIF3kM9lKhoF6xn68ZR9WDYZn3G4puekn8W7x7W8yzwwAbbNzz4RzO2Tk8VHtK35cQGZutTuBWLQYWyVe0='});var xhr=new XMLHttpRequest();xhr.open('POST','/log/decrypt/wear/decryptLogKeys',false);xhr.setRequestHeader('Content-Type','application/json');xhr.withCredentials=true;try{xhr.send(body);}catch(e){return 'ERR:'+String(e)+':'+xhr.status;}return xhr.responseText;})()" in theTab)
  return r
end tell
