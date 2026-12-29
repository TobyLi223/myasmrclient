package com.asmrclient.mediahttp

import java.io.IOException

/** The current media load must stop after verification was unavailable or unsuccessful. */
class JapaneseAsmrVerificationException(message: String) : IOException(message)
