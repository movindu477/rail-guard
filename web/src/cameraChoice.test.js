// npm test (node --test). No packages needed.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { cameraLabel, cameraOptions, defaultCameraKey } from './cameraChoice.js'

// What /api/cameras returned on the development laptop, 18 Dec 2026.
const laptop = [
  { index: 0, modes: ['1280x720'], name: 'USB2.0 HD UVC WebCam', usb_id: '322e:2233', elp: false },
  { index: 1, modes: ['1920x1080', '1280x720'], name: 'HD USB CAMERA', usb_id: '32e4:0317', elp: true },
]

test('the default is the ELP at 1920x1080, not the last option', () => {
  const opts = cameraOptions(laptop)
  assert.equal(opts[opts.length - 1].key, '1:1280x720') // what the old rule picked
  assert.equal(defaultCameraKey(opts), '1:1920x1080')
})

test('a camera added after the ELP (OBS running) does not become the default', () => {
  const obs = { index: 2, modes: ['1920x1080'], name: 'OBS Virtual Camera', usb_id: null, elp: false }
  assert.equal(defaultCameraKey(cameraOptions([...laptop, obs])), '1:1920x1080')
})

test('no ELP plugged in: nothing is pre-selected', () => {
  assert.equal(defaultCameraKey(cameraOptions([laptop[0]])), '')
})

test('a choice the user made is kept', () => {
  assert.equal(defaultCameraKey(cameraOptions(laptop), '1:1280x720'), '1:1280x720')
  assert.equal(defaultCameraKey(cameraOptions(laptop), '3:640x480'), '1:1920x1080')
})

test('the labels say which camera is the ELP', () => {
  const [web, elp] = cameraOptions(laptop)
  assert.equal(cameraLabel(elp), 'Camera 1 — ELP (HD USB CAMERA) — 1920x1080')
  assert.equal(cameraLabel(web), 'Camera 0 — USB2.0 HD UVC WebCam — not the ELP — 1280x720')
})
