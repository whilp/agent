--- One entry point over whatever archive format a file turns out to
--- be: detected from its first bytes, walked through a single entry
--- shape shared by tar (plain or compressed) and zip, and extracted to
--- a destination directory with the usual path-escape refusals a
--- caller expects from something unpacking bytes it did not write;
--- and written, the format chosen by the file's name, through the one
--- writer shape tar and zip share.

local Array = require("cosmic.array")
local Fs = require("cosmic.fs")
local sys = require("cosmic.sys")
local Compress = require("cosmic.compress")
local Failure = require("cosmic.failure")
local Stream = require("cosmic.stream")
local Tar = require("cosmic.tar")
local Zip = require("cosmic.zip")
local String = require("cosmic.string")

--- What a function of this module returns when it refuses what it
--- read or was asked: nil and a Failure of `why` under the module's
--- name. A failure it met (an open's, a read's, a write's) is passed on
--- as it is.
local function refuse(why: string): nil, Failure
  return nil, Failure.new("archive: " .. why)
end

local record Archive
  --- One entry of an archive, whichever format it came from: the
  --- [`Stream.ArchiveEntry`] that tar's and zip's entries are. Teal's
  --- interface conformance is nominal, so the interface is declared in
  --- [`cosmic.stream`], which [`cosmic.tar`] and [`cosmic.zip`] can
  --- require, and not here, where both are required.
  type Entry = Stream.ArchiveEntry

  --- What walks an archive's entries: the [`Stream.ArchiveReader`] that
  --- tar's and zip's readers are, declared in [`cosmic.stream`] for the
  --- reason [`Entry`] is.
  type Reader = Stream.ArchiveReader

  --- What writes an archive: the [`Stream.ArchiveWriter`] that tar's

local function detect(head: string): string
--- instead of vanishing with the unread tail.
local function draining(tr: Tar.Reader, source: Stream.Reader): Archive.Reader
--- `label` names the input in a complaint.
local function open_tar(kind: string, source: Stream.Reader, label: string):
